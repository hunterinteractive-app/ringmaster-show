alter table public.shows
  add column entry_change_breed_through date,
  add column entry_change_variety_through date,
  add column entry_change_class_name_through date,
  add column entry_change_sex_through date,
  add column entry_change_tattoo_through date;

create function entry_sections_private.change_cutoff(p_day date, p_show public.shows)
returns timestamptz language sql stable set search_path = '' as $$
  select coalesce(
    (p_day + 1)::timestamp at time zone
      coalesce(nullif(btrim(p_show.timezone), ''), 'America/Indiana/Indianapolis'),
    p_show.entry_close_at
  );
$$;
revoke all on function entry_sections_private.change_cutoff(date, public.shows) from public, anon;
grant execute on function entry_sections_private.change_cutoff(date, public.shows) to authenticated, service_role;

-- PostgREST computed field on already-visible shows. A null result identifies
-- shows using the original entry-close behavior.
create function public.entry_change_cutoffs(p_show public.shows)
returns jsonb language sql stable set search_path = '' as $$
  select case when num_nonnulls(
    p_show.entry_change_breed_through, p_show.entry_change_variety_through,
    p_show.entry_change_class_name_through, p_show.entry_change_sex_through,
    p_show.entry_change_tattoo_through
  ) > 0 then
    jsonb_build_object(
      'breed', entry_sections_private.change_cutoff(p_show.entry_change_breed_through, p_show),
      'variety', entry_sections_private.change_cutoff(p_show.entry_change_variety_through, p_show),
      'class_name', entry_sections_private.change_cutoff(p_show.entry_change_class_name_through, p_show),
      'sex', entry_sections_private.change_cutoff(p_show.entry_change_sex_through, p_show),
      'tattoo', entry_sections_private.change_cutoff(p_show.entry_change_tattoo_through, p_show)
    )
  end;
$$;
revoke all on function public.entry_change_cutoffs(public.shows) from public, anon;
grant execute on function public.entry_change_cutoffs(public.shows) to authenticated, service_role;
grant usage on schema entry_sections_private to service_role;

create function entry_sections_private.guard_change_deadlines()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  s public.shows;
  cutoffs jsonb;
  change record;
  deadline_now timestamptz;
begin
  -- Staff corrections and system jobs continue to use their existing rules.
  if auth.uid() is null or coalesce(
    public.user_can_manage_entries(old.show_id) or public.user_can_manage_show_settings(old.show_id),
    false
  ) then
    return new;
  end if;

  select * into s from public.shows where id = old.show_id for share;
  cutoffs := public.entry_change_cutoffs(s);
  if cutoffs is null then return new; end if;
  deadline_now := clock_timestamp();

  if s.is_locked or s.finalized_at is not null then
    raise exception 'Show is locked. Changes are not allowed.';
  end if;
  if new.show_id is distinct from old.show_id then
    raise exception 'An entry cannot be moved to a different show.';
  end if;
  if deadline_now >= s.entry_close_at and (
    new.section_id is distinct from old.section_id or
    new.exhibitor_id is distinct from old.exhibitor_id or
    new.animal_id is distinct from old.animal_id or
    new.species is distinct from old.species or
    new.is_fur is distinct from old.is_fur
  ) then
    raise exception 'Entries cannot be moved or swapped after entry close.';
  end if;

  for change in
    select * from (values
      ('breed', 'Breed', lower(btrim(new.breed)) is distinct from lower(btrim(old.breed))
        or new.species is distinct from old.species),
      ('variety', 'Variety', lower(btrim(new.variety)) is distinct from lower(btrim(old.variety))
        or new.fur_variety is distinct from old.fur_variety),
      ('class_name', 'Class', new.class_name is distinct from old.class_name),
      ('sex', 'Sex', lower(btrim(new.sex)) is distinct from lower(btrim(old.sex))),
      ('tattoo', 'Ear number', new.tattoo is distinct from old.tattoo)
    ) as fields(key, label, changed)
    where fields.changed
  loop
    if deadline_now >= (cutoffs ->> change.key)::timestamptz then
      raise exception 'The % change deadline has passed.', lower(change.label);
    end if;
    if change.key = 'variety' and length(new.variety) > 120 then
      raise exception 'Enter a variety of 120 characters or fewer.';
    end if;
    if change.key = 'sex' and (
      new.sex is null or lower(btrim(new.sex)) not in (
        case when new.species::text = 'cavy' then 'boar' else 'buck' end,
        case when new.species::text = 'cavy' then 'sow' else 'doe' end
      )
    ) then
      raise exception 'Select a valid sex for this species.';
    end if;
  end loop;
  return new;
end;
$$;
revoke all on function entry_sections_private.guard_change_deadlines() from public, anon, authenticated;

create trigger zz_guard_entry_change_deadlines
before update of breed, variety, class_name, sex, tattoo, fur_variety,
  show_id, section_id, exhibitor_id, animal_id, species, is_fur, meat_pen_tattoos
on public.entries
for each row execute function entry_sections_private.guard_change_deadlines();

-- Keep the legacy after-close rules for scratch/restoration. The row trigger
-- checks each actual change, including on individually selected sections.
do $$
declare
  definition text := pg_get_functiondef('entry_sections_private.apply_changes(uuid,uuid[],jsonb,boolean)'::regprocedure);
  old_deadline constant text := 'if not staff and (p_is_scratched is distinct from true) and s.entry_close_at is not null and now()>=s.entry_close_at then';
  old_fields constant text := '(not staff and exists(select 1 from jsonb_object_keys(p_changes) k where k not in (''tattoo'',''class_name'')))';
begin
  if strpos(definition, old_deadline) = 0 or strpos(definition, old_fields) = 0 then
    raise exception 'Review the entry section edit rules before installing change deadlines.';
  end if;
  definition := replace(definition, old_deadline,
    'if not staff and p_is_scratched is distinct from true and now()>=s.entry_close_at
      and (p_is_scratched is not null or public.entry_change_cutoffs(s) is null) then');
  definition := replace(definition, old_fields,
    '(not staff and exists(select 1 from jsonb_object_keys(p_changes) k
      where k not in (''tattoo'',''class_name'')
        and (k not in (''breed'',''variety'',''sex'') or public.entry_change_cutoffs(s) is null)))');
  execute definition;
end;
$$;

-- Both meat pen paths already enforce a tattoo deadline. Use the same cutoff
-- while retaining their existing permissions and validation.
do $$
declare
  definition text;
  old_lookup constant text := 's.entry_close_at';
  new_lookup constant text := 'entry_sections_private.change_cutoff(s.entry_change_tattoo_through, s)';
  signature regprocedure;
begin
  foreach signature in array array[
    'meat_pens_private.update_tattoos(uuid,text[])'::regprocedure,
    'meat_pens_private.enforce_tattoo_deadline()'::regprocedure
  ] loop
    definition := pg_get_functiondef(signature);
    if strpos(definition, old_lookup) = 0 then
      raise exception 'Review the meat pen tattoo deadline before installing change deadlines.';
    end if;
    execute replace(definition, old_lookup, new_lookup);
  end loop;
end;
$$;
