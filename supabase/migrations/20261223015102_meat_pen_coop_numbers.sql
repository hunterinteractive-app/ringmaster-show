create table public.show_meat_pen_coop_numbers (
  entry_id uuid primary key references public.entries(id) on delete cascade,
  show_id uuid not null references public.shows(id) on delete cascade,
  coop_number text not null check (coop_number ~ '^[0-9]+ [AB]$'),
  unique (show_id, coop_number)
);

alter table public.show_meat_pen_coop_numbers enable row level security;
revoke all on public.show_meat_pen_coop_numbers from public, anon, authenticated;
grant select on public.show_meat_pen_coop_numbers to authenticated;
create policy "Show staff can read meat pen coop numbers"
on public.show_meat_pen_coop_numbers for select to authenticated
using (
  public.user_can_manage_show(show_id, auth.uid())
  or public.user_can_manage_entries(show_id, auth.uid())
);

create function meat_pens_private.assign_coop_numbers(p_show_id uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  pending integer;
  assigned integer;
begin
  -- Serialize generators for the show and leave printed assignments in place.
  perform 1 from public.shows
  where id = p_show_id and not coalesce(is_locked, false) and finalized_at is null
  for update;
  if not found or not meat_pens_private.enabled(p_show_id) then
    raise exception 'Meat pen coop numbering requires an unlocked meat pen show.';
  end if;

  with unassigned as materialized (
    select e.id, x.exhibitor_number,
      row_number() over (
        partition by x.exhibitor_number
        order by e.created_at, length(e.meat_pen_id), e.meat_pen_id, e.id
      ) as slot
    from public.entries e
    left join public.exhibitors x on x.id = e.exhibitor_id
    where e.show_id = p_show_id and e.meat_pen_id is not null
      and e.scratched_at is null
      and lower(coalesce(e.status::text, '')) not in ('scratched', 'removed', 'cancelled', 'canceled', 'withdrawn')
      and not exists (
        select 1 from public.show_meat_pen_coop_numbers n where n.entry_id = e.id
      )
  ), available as (
    select x.exhibitor_number, label.coop_number,
      row_number() over (partition by x.exhibitor_number order by suffix) as slot
    from (select distinct exhibitor_number from unassigned where exhibitor_number is not null) x
    cross join (values ('A'), ('B')) s(suffix)
    cross join lateral (select x.exhibitor_number::text || ' ' || s.suffix as coop_number) label
    where not exists (
      select 1 from public.show_meat_pen_coop_numbers n
      where n.show_id = p_show_id and n.coop_number = label.coop_number
    )
  ), inserted as (
    insert into public.show_meat_pen_coop_numbers (entry_id, show_id, coop_number)
    select e.id, p_show_id, a.coop_number
    from unassigned e join available a using (exhibitor_number, slot)
    returning entry_id
  )
  select (select count(*) from unassigned), count(*) into pending, assigned from inserted;

  if pending <> assigned then
    raise exception 'One or more pens need an exhibitor number or have no available A/B slot.';
  end if;
  return assigned;
end;
$$;

create function public.assign_show_meat_pen_coop_numbers(p_show_id uuid)
returns integer language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.user_can_manage_entries(p_show_id, auth.uid()), false) then
    raise exception 'Show entry management permission is required.' using errcode = '42501';
  end if;
  return meat_pens_private.assign_coop_numbers(p_show_id);
end;
$$;

revoke all on function meat_pens_private.assign_coop_numbers(uuid) from public, anon, authenticated;
revoke all on function public.assign_show_meat_pen_coop_numbers(uuid) from public, anon, authenticated;
grant execute on function public.assign_show_meat_pen_coop_numbers(uuid) to authenticated;

notify pgrst, 'reload schema';
