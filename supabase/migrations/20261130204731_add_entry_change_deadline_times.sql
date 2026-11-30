alter table public.shows
  add column entry_change_breed_time time without time zone,
  add column entry_change_variety_time time without time zone,
  add column entry_change_class_name_time time without time zone,
  add column entry_change_sex_time time without time zone,
  add column entry_change_tattoo_time time without time zone;

create function entry_sections_private.change_cutoff(
  p_day date, p_show public.shows, p_time time without time zone
)
returns timestamptz language sql stable set search_path = '' as $$
  select case when p_day is null or p_time is null then
    entry_sections_private.change_cutoff(p_day, p_show)
  else
    (p_day + p_time) at time zone
      coalesce(nullif(btrim(p_show.timezone), ''), 'America/Indiana/Indianapolis')
  end;
$$;
revoke all on function entry_sections_private.change_cutoff(date, public.shows, time without time zone) from public, anon;
grant execute on function entry_sections_private.change_cutoff(date, public.shows, time without time zone) to authenticated, service_role;

create or replace function public.entry_change_cutoffs(p_show public.shows)
returns jsonb language sql stable set search_path = '' as $$
  select case when num_nonnulls(
    p_show.entry_change_breed_through, p_show.entry_change_variety_through,
    p_show.entry_change_class_name_through, p_show.entry_change_sex_through,
    p_show.entry_change_tattoo_through
  ) > 0 then
    jsonb_build_object(
      'breed', entry_sections_private.change_cutoff(p_show.entry_change_breed_through, p_show, p_show.entry_change_breed_time),
      'variety', entry_sections_private.change_cutoff(p_show.entry_change_variety_through, p_show, p_show.entry_change_variety_time),
      'class_name', entry_sections_private.change_cutoff(p_show.entry_change_class_name_through, p_show, p_show.entry_change_class_name_time),
      'sex', entry_sections_private.change_cutoff(p_show.entry_change_sex_through, p_show, p_show.entry_change_sex_time),
      'tattoo', entry_sections_private.change_cutoff(p_show.entry_change_tattoo_through, p_show, p_show.entry_change_tattoo_time)
    )
  end;
$$;

-- Give the meat pen editor and its entry trigger the same ear-number cutoff.
do $$
declare
  definition text;
  old_cutoff constant text := 'entry_sections_private.change_cutoff(s.entry_change_tattoo_through, s)';
  new_cutoff constant text := 'entry_sections_private.change_cutoff(s.entry_change_tattoo_through, s, s.entry_change_tattoo_time)';
  signature regprocedure;
begin
  foreach signature in array array[
    'meat_pens_private.update_tattoos(uuid,text[])'::regprocedure,
    'meat_pens_private.enforce_tattoo_deadline()'::regprocedure
  ] loop
    definition := pg_get_functiondef(signature);
    if strpos(definition, old_cutoff) = 0 then
      raise exception 'Review the meat pen tattoo deadline before adding explicit cutoff times.';
    end if;
    execute replace(definition, old_cutoff, new_cutoff);
  end loop;
end;
$$;
