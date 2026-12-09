alter table public.shows add column national_show_section_ids uuid[];

comment on column public.shows.national_show_section_ids is
  'Explicit national section selection. NULL falls back to the legacy single section, or all sections when the show is national and has no legacy selection.';
comment on column public.shows.national_show_section_id is
  'Legacy single national section. For a multi-section selection it mirrors the first selected section for older clients.';
comment on column public.shows.is_arba_convention is
  'Database-managed ARBA Convention flag, restricted to Super Admins and trusted database roles. Scoring applies to the national sections.';

create function public.validate_national_show_sections()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  if new.national_show_section_ids is null then
    return new;
  end if;

  if cardinality(new.national_show_section_ids) <> (
    select count(*)
    from public.show_sections s
    where s.show_id = new.id and s.is_enabled
      and s.id = any(new.national_show_section_ids)
  ) then
    raise exception 'Choose distinct, enabled sections from this show.'
      using errcode = '22023';
  end if;

  new.national_show_section_id := new.national_show_section_ids[1];
  return new;
end;
$$;
revoke all on function public.validate_national_show_sections() from public, anon, authenticated;

create trigger validate_national_show_sections
before insert or update of national_show_section_ids on public.shows
for each row execute function public.validate_national_show_sections();

-- Keep the existing calculator and its finalized-report behavior, extending
-- only the section-specific national/convention check.
do $migration$
declare
  definition text := pg_get_functiondef('public.calculate_lionhead_sweepstakes(uuid,text,text)'::regprocedure);
  single_selection text := '(sh.national_show_section_id is null or sh.national_show_section_id = s.id)';
begin
  if position(single_selection in definition) = 0 then
    raise exception 'Could not locate the Lionhead national section check.';
  end if;

  execute replace(definition, single_selection,
    'coalesce(s.id = any(sh.national_show_section_ids), sh.national_show_section_id is null or sh.national_show_section_id = s.id)');
end;
$migration$;

notify pgrst, 'reload schema';
