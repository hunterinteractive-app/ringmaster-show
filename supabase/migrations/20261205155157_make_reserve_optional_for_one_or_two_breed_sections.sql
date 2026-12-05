-- Update the shared readiness check used by judging, closeout, and report generation.
do $migration$
declare
  definition text := pg_get_functiondef('public.show_results_readiness_scoped(uuid,uuid[])'::regprocedure);
  updated text;
begin
  updated := replace(definition,
    $old$as final_award_mode
  from public.shows s where s.id = p_show_id
),$old$,
    $new$as final_award_mode,
    case when (to_jsonb(s)->>'is_single_breed_show')::boolean then
      nullif(to_jsonb(s)->>'single_breed_id', '')::uuid
    end as locked_breed_id
  from public.shows s where s.id = p_show_id
),$new$);
  if updated = definition then raise exception 'Scoped readiness show settings were not found'; end if;
  definition := updated;

  updated := replace(definition, E'final_award_requirements as (\n', $new$configured_show_breeds as (
  select count(*) > 0 as configured,
    coalesce(array_agg(sb.breed_id) filter (where sb.is_enabled), array[]::uuid[]) as enabled_breed_ids
  from public.show_breeds sb
  where sb.show_id = p_show_id
),
reserve_optional_sections as (
  select sec.id as section_id
  from public.show_sections sec
  cross join show_settings ss
  cross join configured_show_breeds cfg
  where sec.show_id = p_show_id
    and sec.id = any(coalesce(p_section_ids, array[]::uuid[]))
    and ss.final_award_mode <> 'four_six_bis'
    and lower(btrim(coalesce(sec.breed_scope, 'all'))) <> 'meat_only'
    and (
      select count(distinct (lower(btrim(b.name)), b.species)) between 1 and 2
      from public.breeds b
      where b.id = any(case
        when ss.locked_breed_id is not null then array[ss.locked_breed_id]
        when cfg.configured then cfg.enabled_breed_ids
        when lower(btrim(coalesce(sec.breed_scope, 'all'))) in ('all', 'all_breed')
          then array[]::uuid[]
        else coalesce(sec.allowed_breed_ids, array[]::uuid[])
      end)
        and b.is_active
        and (b.local_show_id is null or b.local_show_id = p_show_id)
        and nullif(btrim(b.name), '') is not null
        and public.section_allows_breed(sec.id, b.name, b.species::text)
    )
),
final_award_requirements as (
$new$);
  if updated = definition then raise exception 'Scoped readiness final award requirements were not found'; end if;
  definition := updated;

  updated := replace(definition,
    $old$'RIS', 'Reserve in Show', 2, true
  from applicable_final_award_sections s cross join show_settings ss
  where ss.final_award_mode = 'bis_ris'$old$,
    $new$'RIS', 'Reserve in Show', 2, optional_reserve.section_id is null
  from applicable_final_award_sections s cross join show_settings ss
  left join reserve_optional_sections optional_reserve on optional_reserve.section_id = s.section_id
  where ss.final_award_mode = 'bis_ris'$new$);
  if updated = definition then raise exception 'Scoped readiness Reserve in Show rules were not found'; end if;
  definition := updated;

  updated := replace(definition,
    $old$v.award_order, v.required_for_readiness
  from applicable_final_award_sections s cross join show_settings ss
  cross join (values ('BIS'$old$,
    $new$v.award_order,
    v.required_for_readiness and (v.award_kind <> '1RIS' or optional_reserve.section_id is null)
  from applicable_final_award_sections s cross join show_settings ss
  left join reserve_optional_sections optional_reserve on optional_reserve.section_id = s.section_id
  cross join (values ('BIS'$new$);
  if updated = definition then raise exception 'Scoped readiness ranked Reserve in Show rules were not found'; end if;
  execute updated;
end;
$migration$;
