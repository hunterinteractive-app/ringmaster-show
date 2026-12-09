-- Leave previously locked/finalized shows on their original rules. Store the
-- rule for editable and new shows so it still applies after they are locked.
alter table public.shows add column use_cavy_final_awards boolean;
alter table public.shows alter column use_cavy_final_awards set default true;

update public.shows
set use_cavy_final_awards = true
where not coalesce(is_locked, false) and finalized_at is null;

do $migration$
declare
  definition text := pg_get_functiondef('public.show_results_readiness_scoped(uuid,uuid[])'::regprocedure);
  updated text;
begin
  updated := replace(definition, $old$as locked_breed_id
  from public.shows$old$, $new$as locked_breed_id,
    coalesce(s.use_cavy_final_awards, false) as use_cavy_final_awards
  from public.shows$new$);
  if updated = definition then raise exception 'Readiness show settings not found'; end if;
  definition := updated;

  updated := replace(definition, $old$applicable_final_award_sections as ($old$, $new$species_final_award_modes as (
  select species.species_key,
    case when ss.use_cavy_final_awards and species.species_key = 'cavy'
      then 'cavy_bis_optional_ris' else ss.final_award_mode end as final_award_mode
  from show_settings ss cross join (values ('rabbit'), ('cavy')) species(species_key)
),
applicable_final_award_sections as ($new$);
  if updated = definition then raise exception 'Readiness applicable sections not found'; end if;
  definition := updated;

  updated := replace(definition, $old$cross join show_settings ss
  where ss.final_award_mode in ('four_six_bis', 'bis_ris', 'bis_1ris_2ris', 'bis_1ris_2ris_bbos')
    and (ss.final_award_mode <> 'four_six_bis' or re.species_key = 'rabbit')$old$,
    $new$join species_final_award_modes ss on ss.species_key = re.species_key
  where ss.final_award_mode in ('four_six_bis', 'bis_ris', 'bis_1ris_2ris', 'bis_1ris_2ris_bbos', 'cavy_bis_optional_ris')
    and (ss.final_award_mode <> 'four_six_bis' or re.species_key = 'rabbit')$new$);
  if updated = definition then raise exception 'Readiness applicability rules not found'; end if;
  definition := updated;

  updated := replace(definition, $old$from normalized_final_awards nfa cross join show_settings ss
  where nfa.award_kind is not null and ($old$,
    $new$from normalized_final_awards nfa
  join species_final_award_modes ss on ss.species_key = nfa.species_key
  where nfa.award_kind is not null and (
    (ss.final_award_mode = 'cavy_bis_optional_ris' and nfa.award_kind in ('BOB', 'BIS', 'RIS')) or$new$);
  if updated = definition then raise exception 'Readiness final award codes not found'; end if;
  definition := updated;

  updated := replace(definition, $old$join public.show_sections sec on sec.id = fa.section_id
  cross join show_settings ss$old$, $new$join public.show_sections sec on sec.id = fa.section_id
  join species_final_award_modes ss on ss.species_key = fa.species_key$new$);
  if updated = definition then raise exception 'Readiness invalid award rules not found'; end if;
  definition := updated;
  definition := replace(definition,
    $old$ss.final_award_mode = 'bis_ris' and fa.award_kind$old$,
    $new$ss.final_award_mode in ('bis_ris', 'cavy_bis_optional_ris') and fa.award_kind$new$);

  updated := replace(definition,
    $old$from applicable_final_award_sections s cross join show_settings ss$old$,
    $new$from applicable_final_award_sections s
  join species_final_award_modes ss on ss.species_key = s.species_key$new$);
  if updated = definition then raise exception 'Readiness award requirements not found'; end if;
  definition := updated;

  updated := replace(definition, $old$final_award_requirements as (
$old$, $new$final_award_requirements as (
  select s.section_id, s.species_key, s.section_label, s.sort_order,
    'BIS'::text as award_kind, 'Best in Show'::text as award_label, 1 as award_order, true as required_for_readiness
  from applicable_final_award_sections s
  join species_final_award_modes ss on ss.species_key = s.species_key
  where ss.final_award_mode = 'cavy_bis_optional_ris'
  union all
  select s.section_id, s.species_key, s.section_label, s.sort_order,
    'RIS', 'Reserve in Show', 2, false
  from applicable_final_award_sections s
  join species_final_award_modes ss on ss.species_key = s.species_key
  where ss.final_award_mode = 'cavy_bis_optional_ris'
    and ((select count(*) from bob_awards b
      where b.section_id = s.section_id and b.species_key = s.species_key) > 1
      or exists (select 1 from final_awards fa where fa.section_id = s.section_id
        and fa.species_key = s.species_key and fa.award_kind = 'RIS'))
  union all
$new$);
  if updated = definition then raise exception 'Readiness requirements union not found'; end if;
  definition := updated;

  updated := replace(definition, $old$from final_awards fa cross join show_settings ss$old$,
    $new$from final_awards fa join species_final_award_modes ss on ss.species_key = fa.species_key$new$);
  if updated = definition then raise exception 'Readiness award conflicts not found'; end if;
  execute updated;

  definition := pg_get_functiondef('public.get_qr_results_context(uuid,uuid,text)'::regprocedure);
  updated := replace(definition, $old$'final_award_mode',sh.final_award_mode,$old$,
    $new$'final_award_mode',sh.final_award_mode,'use_cavy_final_awards',sh.use_cavy_final_awards,$new$);
  if updated = definition then raise exception 'QR results show settings not found'; end if;
  execute updated;

  definition := pg_get_functiondef('private.mutate_workspace_lineup(uuid,jsonb,text,jsonb)'::regprocedure);
  updated := replace(definition, $old$(v_mode='four_six_bis' and v_award in ('BEST4','BEST6','BIS')) or$old$,
    $new$(v_award='CAVY_FINALS' and exists (
   select 1 from public.shows s where s.id=v_section.show_id and s.use_cavy_final_awards
     and not coalesce(s.is_locked,false) and s.finalized_at is null
 )) or
 (v_mode='four_six_bis' and v_award in ('BEST4','BEST6','BIS')) or$new$);
  if updated = definition then raise exception 'Lineup award options not found'; end if;
  definition := updated;
  updated := replace(definition, $old$v_label:=case v_award when 'BEST4'$old$,
    $new$v_label:=case v_award when 'CAVY_FINALS' then 'Cavy BIS / optional RIS' when 'BEST4'$new$);
  if updated = definition then raise exception 'Lineup award labels not found'; end if;
  execute updated;

  definition := pg_get_functiondef('private.result_lineup_award_judge(uuid,uuid,text,text)'::regprocedure);
  updated := replace(definition, $old$s.priority + case when p.award_code = 'FINALS' then 1 else 0 end as priority
    from sections s join public.workspace_specialties p on p.award_section_id = s.id
    where upper(p.award_code) = case p_award_code$old$,
    $new$case when p.award_code = 'CAVY_FINALS' then -1
        else s.priority + case when p.award_code = 'FINALS' then 1 else 0 end end as priority
    from sections s join public.workspace_specialties p on p.award_section_id = s.id
    where (p.award_code = 'CAVY_FINALS' and p_species = 'cavy'
           and p_award_code in ('BIS','RIS'))
       or ((p_species <> 'cavy' or s.priority = 0 or not exists (
            select 1 from public.shows sh where sh.id = p_show_id and sh.use_cavy_final_awards
           )) and (upper(p.award_code) = case p_award_code$new$);
  if updated = definition then raise exception 'Lineup award judge priority not found'; end if;
  definition := updated;
  updated := replace(definition, $old$or (p.award_code = 'FINALS' and p_award_code in ('BIS','RIS','1RIS','2RIS','BBOS'))$old$,
    $new$or (p.award_code = 'FINALS' and p_award_code in ('BIS','RIS','1RIS','2RIS','BBOS'))))$new$);
  if updated = definition then raise exception 'Lineup combined award judge rule not found'; end if;
  execute updated;
end;
$migration$;

notify pgrst, 'reload schema';
