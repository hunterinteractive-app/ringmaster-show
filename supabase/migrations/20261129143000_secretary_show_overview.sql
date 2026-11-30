create or replace function public.secretary_show_overview(p_show_id uuid)
returns jsonb
language plpgsql stable security invoker
set search_path = ''
as $$
declare
  overview jsonb;
begin
  if not coalesce(public.user_can_manage_entries(p_show_id), false) then
    raise exception 'You do not have permission to view this show overview.'
      using errcode = '42501';
  end if;

  with sections as (
    select
      id, sort_order,
      coalesce(
        nullif(btrim(display_name), ''),
        nullif(concat_ws(' ', nullif(initcap(btrim(kind)), ''), nullif(upper(btrim(letter)), '')), ''),
        'Section'
      ) as label
    from public.show_sections
    where show_id = p_show_id and is_enabled
  ), active_entries as (
    select e.section_id, e.exhibitor_id, e.species, e.breed
    from public.entries e
    join sections s on s.id = e.section_id
    where e.show_id = p_show_id and e.scratched_at is null
      and lower(btrim(coalesce(e.status, ''))) not in
        ('scratched', 'removed', 'canceled', 'cancelled', 'withdrawn')
  ), section_counts as (
    select s.id, s.label, s.sort_order, count(e.section_id) as count
    from sections s
    left join active_entries e on e.section_id = s.id
    group by s.id, s.label, s.sort_order
  ), breed_counts as (
    select
      coalesce(min(nullif(btrim(breed), '')), 'Unknown breed') as breed,
      initcap(lower(btrim(species::text))) as species,
      count(*) as count
    from active_entries
    group by lower(btrim(coalesce(breed, ''))), lower(btrim(species::text))
    order by count desc, breed, species
    limit 5
  )
  select jsonb_build_object(
    'active_entries', (select count(*) from active_entries),
    'exhibitors', (select count(distinct exhibitor_id) from active_entries),
    'sections', (
      select coalesce(jsonb_agg(jsonb_build_object('label', label, 'count', count)
                                order by sort_order, label, id), '[]'::jsonb)
      from section_counts
    ),
    'breeds', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'label', concat_ws(' · ', breed, nullif(species, '')), 'count', count
      ) order by count desc, breed, species), '[]'::jsonb)
      from breed_counts
    )
  ) into overview;

  return overview;
end;
$$;

revoke all on function public.secretary_show_overview(uuid) from public, anon;
grant execute on function public.secretary_show_overview(uuid) to authenticated, service_role;
