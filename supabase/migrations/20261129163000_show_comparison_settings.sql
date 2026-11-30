create schema if not exists show_comparison_private;
grant usage on schema show_comparison_private to authenticated;

-- A missing row uses the automatic matches. An empty array is a saved selection.
create table show_comparison_private.settings (
  show_id uuid primary key references public.shows(id) on delete cascade,
  comparison_ids uuid[] not null check (cardinality(comparison_ids) <= 3)
);

alter table show_comparison_private.settings enable row level security;
grant select, insert, update, delete on show_comparison_private.settings to authenticated;

create policy read_comparison_settings on show_comparison_private.settings
  for select to authenticated
  using (public.user_can_manage_entries(show_id));

create policy manage_comparison_settings on show_comparison_private.settings
  for all to authenticated
  using (public.user_can_manage_show_settings(show_id))
  with check (public.user_can_manage_show_settings(show_id));

create function show_comparison_private.eligible_shows(
  p_show_id uuid, p_comparison_ids uuid[] default null
)
returns table(show_id uuid, show_name text, show_date date, club_name text)
language sql stable security invoker set search_path = ''
as $$
  select p.id, p.name, p.start_date, p.club_name
  from public.shows c
  join public.shows p on p.id <> c.id and p.start_date is not null
    and coalesce(p.end_date, p.start_date) < least(c.start_date, current_date)
    and p.is_test = c.is_test
  where c.id = p_show_id and c.start_date is not null
    and public.user_can_manage_entries(c.id)
    and (p.is_published or p.is_locked)
    and (p_comparison_ids is null or p.id = any(p_comparison_ids))
    and public.user_can_manage_entries(p.id)
    and exists (select 1 from public.entries e where e.show_id = p.id);
$$;

revoke all on function show_comparison_private.eligible_shows(uuid, uuid[]) from public, anon;
grant execute on function show_comparison_private.eligible_shows(uuid, uuid[]) to authenticated;

create function public.get_show_comparison(p_show_id uuid)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  selected_ids uuid[];
  result jsonb;
begin
  if not coalesce(public.user_can_manage_entries(p_show_id), false) then
    raise exception 'You do not have permission to view this show comparison.'
      using errcode = '42501';
  end if;

  select comparison_ids into selected_ids
  from show_comparison_private.settings where show_id = p_show_id;

  if not found then
    return jsonb_build_object('automatic', true, 'shows', public.secretary_show_history(p_show_id));
  end if;

  with selected as materialized (
    select s.*, public.secretary_show_overview(s.show_id) as totals
    from show_comparison_private.eligible_shows(p_show_id, selected_ids) s
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'show_id', show_id, 'show_name', show_name, 'show_date', show_date,
    'match_type', 'manual',
    'active_entries', totals->'active_entries', 'exhibitors', totals->'exhibitors'
  ) order by show_date desc, show_name, show_id), '[]'::jsonb) into result
  from selected;

  return jsonb_build_object('automatic', false, 'shows', result);
end;
$$;

create function public.find_show_comparison_options(p_show_id uuid, p_search text default '')
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  result jsonb;
begin
  if not coalesce(public.user_can_manage_show_settings(p_show_id), false) then
    raise exception 'You do not have permission to edit this show comparison.'
      using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(to_jsonb(s) order by s.show_date desc, s.show_name, s.show_id), '[]'::jsonb)
  into result
  from (
    select * from show_comparison_private.eligible_shows(p_show_id)
    where strpos(
      lower(concat_ws(' ', show_name, club_name, show_date::text)),
      lower(btrim(coalesce(p_search, '')))
    ) > 0 or btrim(coalesce(p_search, '')) = ''
    order by show_date desc, show_name, show_id
    limit 40
  ) s;
  return result;
end;
$$;

create function public.set_show_comparison(p_show_id uuid, p_comparison_ids uuid[])
returns void
language plpgsql security invoker set search_path = ''
as $$
begin
  if not coalesce(public.user_can_manage_show_settings(p_show_id), false) then
    raise exception 'You do not have permission to edit this show comparison.'
      using errcode = '42501';
  end if;

  if p_comparison_ids is null then
    delete from show_comparison_private.settings where show_id = p_show_id;
    return;
  end if;

  if cardinality(p_comparison_ids) > 3 or array_position(p_comparison_ids, null) is not null
    or cardinality(p_comparison_ids) <> (
      select count(*) from show_comparison_private.eligible_shows(p_show_id, p_comparison_ids)
    )
  then
    raise exception 'Choose up to three different past shows with entry data.'
      using errcode = '22023';
  end if;

  insert into show_comparison_private.settings (show_id, comparison_ids)
  values (p_show_id, p_comparison_ids)
  on conflict (show_id) do update set comparison_ids = excluded.comparison_ids;
end;
$$;

revoke all on function public.get_show_comparison(uuid),
  public.find_show_comparison_options(uuid, text), public.set_show_comparison(uuid, uuid[]) from public, anon;
grant execute on function public.get_show_comparison(uuid),
  public.find_show_comparison_options(uuid, text), public.set_show_comparison(uuid, uuid[]) to authenticated;
