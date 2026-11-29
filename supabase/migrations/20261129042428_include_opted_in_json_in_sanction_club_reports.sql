-- Make the existing companion insert safe when a sanction correction has
-- already prepared the same export or an older queued companion exists.
create or replace function public.queue_opted_in_sweepstakes_json_export()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_metadata jsonb;
  v_scope_key text;
begin
  if new.report_name <> 'sweepstakes_report'::public.report_type
     or not exists (
       select 1 from public.sweepstakes_json_export_opt_ins opt_in
       where opt_in.enabled
         and lower(btrim(opt_in.club_name)) = lower(btrim(coalesce(new.metadata ->> 'club_name', '')))
         and (
           btrim(opt_in.breed_name) = '*'
           or lower(btrim(opt_in.breed_name)) = lower(btrim(coalesce(new.metadata ->> 'breed_name', '')))
         )
     ) then
    return new;
  end if;

  v_metadata := new.metadata || jsonb_build_object('delivery_type', 'club');
  v_scope_key := public.closeout_artifact_scope_key(
    new.show_id, 'sweepstakes_json_export'::public.report_type,
    new.section_ids, v_metadata
  );
  v_metadata := v_metadata || jsonb_build_object('scope_key', v_scope_key);

  insert into public.show_report_artifacts (
    show_id, finalize_run_id, report_name, artifact_status, metadata,
    is_current, scope_key, section_ids
  ) values (
    new.show_id, new.finalize_run_id, 'sweepstakes_json_export', 'queued',
    v_metadata, new.is_current, v_scope_key, new.section_ids
  )
  on conflict (finalize_run_id, artifact_key)
    where finalize_run_id is not null and artifact_key is not null
  do nothing;
  return new;
end;
$function$;

-- Include the companion in the confirmation and the exact render/send set.
create or replace function private.sanction_club_report_targets(p_show_id uuid,p_changes jsonb)
returns table(sanction_id uuid,section_label text,club_name text,recipient text,
  finalize_run_id uuid,report_name public.report_type,scope_key text,section_ids uuid[],
  metadata jsonb,artifact_key text)
language sql stable set search_path='' as $$
  select s.id,coalesce(nullif(btrim(sec.display_name),''),initcap(sec.kind::text)||' '||sec.letter),
    btrim(s.club_name),destination.email,f.id,report.name,scope.scope_key,
    scope.section_ids,scope.metadata,scope.artifact_key
  from jsonb_each_text(p_changes) as changed(id,number)
  join public.show_sanctions s on s.id::text=changed.id and s.show_id=p_show_id
    and btrim(s.sanction_number)=changed.number
  join public.show_sections sec on sec.id=s.section_id and sec.show_id=s.show_id and sec.is_enabled
  join public.shows sh on sh.id=s.show_id and not coalesce(sh.email_sending_disabled,false)
    and not coalesce(sh.is_demo,false)
  join lateral (
    select r.id,r.scope_label,r.section_ids from public.show_finalize_runs r
    where r.show_id=p_show_id and r.run_status='completed' and sec.id=any(r.section_ids)
    order by r.created_at desc,r.id desc limit 1
  ) f on true
  cross join lateral (select upper(btrim(s.sanctioning_body)) as body) kind
  join lateral (
    select distinct lower(e.species::text) as name from public.entries e
    where e.show_id=p_show_id and e.section_id=sec.id and e.is_shown and e.scratched_at is null
      and (kind.body='STATE CLUB'
        or (lower(btrim(s.breed_name))='cavy' and e.species::text='cavy')
        or (lower(btrim(s.breed_name))<>'cavy' and lower(btrim(e.breed))=lower(btrim(s.breed_name))
          and (e.species::text='rabbit' or not exists (
            select 1 from public.breeds b where b.is_active and b.species::text='rabbit'
              and lower(btrim(b.name))=lower(btrim(s.breed_name))
          ))))
      and lower(e.species::text) in ('rabbit','cavy')
  ) species on true
  left join lateral (
    select btrim(c.email) as email from public.state_club_report_contacts c
    where kind.body='STATE CLUB' and c.is_active and lower(btrim(c.club_name))=lower(btrim(s.club_name))
      and lower(btrim(c.species)) in (species.name,'combined') and nullif(btrim(c.email),'') is not null
    order by (lower(btrim(c.species))=species.name) desc,c.updated_at desc nulls last,c.id limit 1
  ) contact on true
  cross join lateral (select lower(coalesce(contact.email,btrim(s.sweepstakes_email))) as email) destination
  cross join lateral unnest((case
    when kind.body='STATE CLUB' then array['details_by_breed','exh_by_breed','best_display_report']
    when kind.body='NATIONAL CLUB' and species.name='cavy' then
      array['sweepstakes_report','breed_results_detail_report','details_by_breed','exh_by_breed']
    else array['sweepstakes_report','breed_results_detail_report']
  end || case
    when kind.body in ('NATIONAL CLUB','STATE BREED CLUB') and exists (
      select 1 from public.sweepstakes_json_export_opt_ins opt_in
      where opt_in.enabled
        and lower(btrim(opt_in.club_name))=lower(btrim(s.club_name))
        and (btrim(opt_in.breed_name)='*'
          or lower(btrim(opt_in.breed_name))=case
            when species.name='cavy' then 'cavy' else lower(btrim(s.breed_name)) end)
    ) then array['sweepstakes_json_export']
    else array[]::text[]
  end)::public.report_type[]) report(name)
  cross join lateral public.resolve_closeout_artifact_scope(p_show_id,f.id,report.name,
    jsonb_build_object('section_id',sec.id,'section_label',sec.display_name,
      'scope_label',f.scope_label,'scope',upper(sec.kind::text),'show_letter',upper(sec.letter),
      'show_letters',(select array_agg(distinct upper(z.letter)) from public.show_sections z where z.id=any(f.section_ids)),
      'species',species.name,'breed_name',case when kind.body='STATE CLUB' then ''
        when species.name='cavy' then 'Cavy' else btrim(s.breed_name) end,
      'club_name',btrim(s.club_name),'sweepstakes_email',destination.email,
      'sanction_number',changed.number,'sanctioning_body',kind.body,'delivery_type','club',
      'sanction_update_id',s.id)) scope
  where changed.number<>'' and kind.body in ('NATIONAL CLUB','STATE BREED CLUB','STATE CLUB')
    and nullif(btrim(s.club_name),'') is not null
    and destination.email ~ '^[^[:space:],;@]+@[^[:space:],;@]+[.][^[:space:],;@]+$'
    and scope.is_repairable and scope.section_ids=array[sec.id]
    and exists (
      select 1 from public.show_report_artifacts a
      where a.show_id=p_show_id and a.finalize_run_id is not null
        and (a.generated_at is not null or a.metadata ? 'sanction_update_id')
        and a.report_name in ('arba_report','sweepstakes_report','breed_results_detail_report',
          'details_by_breed','exh_by_breed','best_display_report','exhibitor_report','legs')
    );
$$;
