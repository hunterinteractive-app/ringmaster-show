alter table public.entry_awards
  add column award_judge_id uuid references public.judges(id);

create or replace function private.result_final_award_code(p_code text)
returns text language sql immutable set search_path = '' as $$
  select case
    when code in ('bis','bestinshow','bestinshowrabbit','bestinshowcavy') then 'BIS'
    when code in ('ris','rbis','reserveinshow','reservebestinshow') then 'RIS'
    when code in ('1ris','1stris','firstris','1streserveinshow','firstreserveinshow') then '1RIS'
    when code in ('2ris','2ndris','secondris','2ndreserveinshow','secondreserveinshow') then '2RIS'
    when code in ('b4c','best4','best4class','bestfourclass') then 'B4C'
    when code in ('b6c','best6','best6class','bestsixclass') then 'B6C'
    when code in ('bbos','bestofthebestopposite') then 'BBOS'
  end
  from regexp_replace(lower(p_code), '[^a-z0-9]', '', 'g') as code;
$$;

-- Prefer a matching cavy finals plan where older shows stored it on a separate
-- section. Then prefer the exact award over a combined finals assignment.
create or replace function private.result_lineup_award_judge(
  p_show_id uuid, p_section_id uuid, p_species text, p_award_code text
) returns uuid language sql stable set search_path = '' as $$
  with sections as (
    select p_section_id as id, 2 as priority
    union all
    select legacy.id, 0
    from public.show_sections target
    join public.show_sections legacy on legacy.show_id = target.show_id
      and legacy.kind = target.kind and legacy.judging_date = target.judging_date
      and legacy.is_enabled = false
      and lower(trim(legacy.display_name)) = 'acba ' || lower(target.kind::text)
        || ' show ' || lower(target.letter)
    where target.id = p_section_id and target.show_id = p_show_id
      and p_species = 'cavy'
  ), plans as (
    select p.table_number, p.sort_order,
      s.priority + case when p.award_code = 'FINALS' then 1 else 0 end as priority
    from sections s join public.workspace_specialties p on p.award_section_id = s.id
    where upper(p.award_code) = case p_award_code
      when 'B4C' then 'BEST4' when 'B6C' then 'BEST6' when '1RIS' then 'RIS'
      else p_award_code end
      or (p.award_code = 'FINALS' and p_award_code in ('BIS','RIS','1RIS','2RIS','BBOS'))
  ), judges as (
    select p.priority, j.judge_id
    from plans p left join lateral (
      select a.judge_id from public.show_judging_assignments a
      where a.show_id = p_show_id and a.is_judge_change
        and a.table_number = p.table_number and a.sort_order <= p.sort_order
      order by a.sort_order desc fetch first 1 row with ties
    ) j on true
  )
  select case when count(distinct judge_id) = 1 and count(*) = count(judge_id)
    then min(judge_id::text)::uuid end
  from judges where priority = (select min(priority) from judges);
$$;

revoke all on function private.result_final_award_code(text),
  private.result_lineup_award_judge(uuid,uuid,text,text) from public, anon, authenticated;

create or replace function public.get_results_award_judges(
  p_show_id uuid, p_entry_id uuid, p_is_qr_entry_mode boolean
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_entry public.entries%rowtype;
  v_species text;
begin
  select * into v_entry from public.entries where id = p_entry_id and show_id = p_show_id;
  if not found then raise exception 'Entry not found'; end if;
  if p_is_qr_entry_mode then
    perform qr_results_private.assert_scope(p_show_id, v_entry.section_id, v_entry.breed);
  elsif coalesce(auth.jwt()->>'role','') <> 'service_role'
    and not (session_user in ('postgres','supabase_admin') and current_setting('role') = 'none') and
    (auth.uid() is null or not coalesce(public.user_can_enter_results(p_show_id)
      or public.user_can_manage_entries(p_show_id)
      or public.user_can_finalize_show(p_show_id, auth.uid()), false)) then
    raise exception 'You do not have permission to view judges for this entry.' using errcode = '42501';
  end if;
  v_species := case when lower(v_entry.species::text) = 'cavy'
    or lower(trim(v_entry.sex)) in ('boar','sow') then 'cavy' else 'rabbit' end;
  return coalesce((
    select jsonb_object_agg(code, judge_id) filter (where judge_id is not null)
    from (
      select code, coalesce(
        (select a.award_judge_id from public.entry_awards a
          where a.show_id = p_show_id and a.entry_id = p_entry_id
            and private.result_final_award_code(a.award_code) = code
            and a.award_judge_id is not null order by a.award_code limit 1),
        private.result_lineup_award_judge(p_show_id, v_entry.section_id, v_species, code)
      ) as judge_id
      from unnest(array['BIS','RIS','1RIS','2RIS','B4C','B6C','BBOS']) as code
    ) picked
  ), '{}'::jsonb);
end;
$$;

create or replace function public.save_results_entry_with_award_judges(
  p_show_id uuid, p_entry_id uuid, p_placement text, p_result_status text,
  p_disqualified_reason text, p_is_shown boolean, p_is_disqualified boolean,
  p_judged_by_show_judge_id uuid, p_result_entered_by_name text,
  p_result_entered_by_phone text, p_awards text[], p_is_qr_entry_mode boolean,
  p_award_judges jsonb
) returns table(id uuid, placement integer, result_status text, judged_by_show_judge_id uuid)
language plpgsql security definer set search_path = '' as $$
declare
  v_award text;
  v_judge_value text;
  v_judge uuid;
begin
  -- The existing function applies staff and public QR authorization, preserves
  -- result audit fields, and saves the winner in this same transaction.
  return query select * from public.save_results_entry(
    p_show_id, p_entry_id, p_placement, p_result_status, p_disqualified_reason,
    p_is_shown, p_is_disqualified, p_judged_by_show_judge_id,
    p_result_entered_by_name, p_result_entered_by_phone, p_awards, p_is_qr_entry_mode
  );
  if exists(select 1 from public.shows s where s.id = p_show_id
    and (s.is_locked or s.finalized_at is not null)) then
    raise exception 'This show is locked. Reopen it before changing results.';
  end if;

  if p_award_judges is null or p_award_judges = '{}'::jsonb then
    raise exception 'Select an award judge.' using errcode = '23514';
  end if;
  for v_award, v_judge_value in select key, value from jsonb_each_text(p_award_judges)
  loop
    if not exists (select 1 from unnest(p_awards) a where private.result_final_award_code(a) = v_award) then
      raise exception 'This award was not selected for the entry.' using errcode = '23514';
    end if;
    v_judge := v_judge_value::uuid;
    if v_judge is null or not exists (
      select 1 from public.judge_assignments j where j.show_id = p_show_id and j.judge_id = v_judge
    ) then
      raise exception 'Select an assigned show judge for %.', v_award using errcode = '23514';
    end if;
    update public.entry_awards a set award_judge_id = v_judge
    where a.show_id = p_show_id and a.entry_id = p_entry_id
      and private.result_final_award_code(a.award_code) = v_award
      and a.award_judge_id is distinct from v_judge;
  end loop;
end;
$$;

revoke all on function public.get_results_award_judges(uuid,uuid,boolean),
  public.save_results_entry_with_award_judges(uuid,uuid,text,text,text,boolean,boolean,uuid,text,text,text[],boolean,jsonb)
  from public, anon, authenticated;
grant execute on function public.get_results_award_judges(uuid,uuid,boolean),
  public.save_results_entry_with_award_judges(uuid,uuid,text,text,text,boolean,boolean,uuid,text,text,text[],boolean,jsonb)
  to anon, authenticated, service_role;

do $migration$
declare
  v_definition text := pg_get_functiondef('public.show_results_readiness_scoped(uuid,uuid[])'::regprocedure);
  v_updated text;
begin
  v_updated := replace(v_definition, E'counts as (\n  select (select total from missing_placement)', $body$missing_award_judges as (
  select coalesce(jsonb_agg(jsonb_build_object(
    'entry_id', fa.entry_id, 'section_id', fa.section_id, 'species', fa.species_key,
    'section_label', coalesce(nullif(trim(sec.display_name), ''), initcap(sec.kind::text) || ' ' || upper(sec.letter)),
    'award_code', fa.award_kind,
    'award_label', case fa.award_kind
      when 'BIS' then 'Best in Show' when 'RIS' then 'Reserve in Show'
      when '1RIS' then 'First Reserve in Show' when '2RIS' then 'Second Reserve in Show'
      when 'B4C' then 'Best 4-Class' when 'B6C' then 'Best 6-Class'
      when 'BBOS' then 'Best of the Best Opposite' end
  ) order by sec.sort_order, fa.species_key, fa.award_kind, fa.entry_id), '[]'::jsonb) as items
  from final_awards fa
  join public.show_sections sec on sec.id = fa.section_id
  where fa.award_kind in ('BIS','RIS','1RIS','2RIS','B4C','B6C','BBOS')
    and public.get_results_award_judges(p_show_id, fa.entry_id, false)->>fa.award_kind is null
),
counts as (
  select (select total from missing_placement)$body$);
  if v_updated = v_definition then raise exception 'Scoped readiness award counts were not found'; end if;
  v_definition := v_updated;
  v_updated := replace(v_definition, $old$and invalid_final_award_count = 0,$old$, $new$and invalid_final_award_count = 0
    and (select jsonb_array_length(items) from missing_award_judges) = 0,
  'missing_final_award_judge_count', (select jsonb_array_length(items) from missing_award_judges),
  'missing_final_award_judges', (select items from missing_award_judges),$new$);
  if v_updated = v_definition then raise exception 'Scoped readiness output was not found'; end if;
  execute v_updated;
end;
$migration$;

notify pgrst, 'reload schema';
