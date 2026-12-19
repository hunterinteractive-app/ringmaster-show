-- National clubs can reuse a sanction number across breeds or sections.
-- A report is ready only when the artifact belongs to the same breed and section.
create or replace function public.list_sweepstakes_portal_shows_base()
returns table (
  portal_club_id uuid,
  club_name text,
  show_id uuid,
  show_name text,
  show_date date,
  show_location text,
  breed_name text,
  sanction_number text,
  sanctioning_body text,
  section_label text,
  eligible_entry_count integer,
  report_status text,
  report_artifact_id uuid
)
language sql
stable
security definer
set search_path = ''
as $$
  with assigned_clubs as (
    select distinct portal_club.id, portal_club.name, portal_club.normalized_name
    from public.sweepstakes_portal_clubs portal_club
    left join public.sweepstakes_portal_assignments assignment
      on assignment.portal_club_id = portal_club.id
     and assignment.is_active
     and assignment.normalized_email = lower(coalesce(auth.jwt() ->> 'email', ''))
    where (select public.is_sweepstakes_portal_tester())
       or assignment.id is not null
  )
  , entry_counts as materialized (
    select e.show_id, e.section_id, e.species,
      lower(btrim(coalesce(e.breed, ''))) breed, count(*) n
    from public.entries e
    where e.scratched_at is null and lower(coalesce(e.status,'')) <> 'scratched'
    group by e.show_id, e.section_id, e.species, lower(btrim(coalesce(e.breed, '')))
  ), report_artifacts as (
    select a.show_id,
      lower(btrim(coalesce(a.metadata->>'club_name', ''))) as club,
      btrim(coalesce(a.metadata->>'sanction_number', '')) as sanction,
      lower(btrim(coalesce(a.metadata->>'breed_name', ''))) as breed,
      coalesce(
        nullif(btrim(a.metadata->>'section_id'), ''),
        case when cardinality(a.section_ids) = 1 then a.section_ids[1]::text end
      ) as section_id,
      a.artifact_status,
      a.id
    from public.show_report_artifacts a
    where a.is_current and a.report_name = 'sweepstakes_report'
  ), artifact_counts as materialized (
    select show_id, club, sanction, breed, section_id,
      grouping(breed) = 0 as by_breed,
      grouping(section_id) = 0 as by_section,
      bool_or(artifact_status = 'generated') as generated,
      bool_or(artifact_status = 'failed') as failed,
      bool_or(artifact_status = 'queued') as queued,
      min(id::text) filter (where artifact_status = 'generated') as report_id
    from report_artifacts
    group by grouping sets (
      (show_id, club, sanction),
      (show_id, club, sanction, breed),
      (show_id, club, sanction, breed, section_id)
    )
  )
  select distinct
    portal_club.id,
    portal_club.name,
    sanction.show_id,
    show.name,
    show.start_date,
    show.location_name,
    sanction.breed_name,
    sanction.sanction_number,
    sanction.sanctioning_body,
    coalesce(nullif(section.display_name, ''), initcap(section.kind::text) || ' ' || upper(section.letter::text)),
    coalesce(entry.n,0)::integer,
    case when artifact.generated then 'generated'
      when artifact.failed then 'failed' when artifact.queued then 'queued'
      else 'not_ready' end,
    artifact.report_id::uuid
  from assigned_clubs portal_club
  join public.show_sanctions sanction
    on lower(btrim(coalesce(sanction.club_name, ''))) = portal_club.normalized_name
  join public.shows show on show.id = sanction.show_id
  left join public.show_sections section on section.id = sanction.section_id
  left join lateral (
    select sum(e.n) n from entry_counts e
    where e.show_id=sanction.show_id
      and (sanction.section_id is null or e.section_id=sanction.section_id)
      and case
        when upper(btrim(sanction.sanctioning_body)) = 'STATE CLUB' then true
        when lower(btrim(coalesce(sanction.breed_name, ''))) = 'cavy' then e.species = 'cavy'
        else e.breed = lower(btrim(coalesce(sanction.breed_name, '')))
      end
  ) entry on true
  cross join lateral (
    select coalesce(upper(btrim(sanction.sanctioning_body)) = 'NATIONAL CLUB', false) as is_national
  ) scope
  left join artifact_counts artifact on artifact.show_id = sanction.show_id
    and artifact.club = portal_club.normalized_name
    and artifact.sanction = btrim(coalesce(sanction.sanction_number, ''))
    and artifact.by_breed = scope.is_national
    and artifact.by_section = (scope.is_national and sanction.section_id is not null)
    and (not artifact.by_breed or artifact.breed = lower(btrim(coalesce(sanction.breed_name, ''))))
    and (not artifact.by_section or artifact.section_id = sanction.section_id::text)
  where show.id not in (
    '9dac84c0-1ee4-48fc-92ab-ccf695635def'::uuid,
    '351c2d5b-da1b-4255-9284-34a120af71a2'::uuid,
    '736f5141-23b9-45ee-b474-ff65d6c88c12'::uuid,
    '0f432fe8-2be2-467a-842f-ff3777436992'::uuid
  );
$$;
