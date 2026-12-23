create or replace function meat_pens_private.assign_coop_numbers(p_show_id uuid)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  pending integer;
  assigned integer;
begin
  -- Serialize generators and keep existing labels stable after printing.
  perform 1 from public.shows
  where id = p_show_id and not coalesce(is_locked, false) and finalized_at is null
  for update;
  if not found or not meat_pens_private.enabled(p_show_id) then
    raise exception 'Meat pen coop numbering requires an unlocked meat pen show.';
  end if;

  with unassigned as materialized (
    select e.id, x.id as exhibitor_id, x.exhibitor_number,
      row_number() over (
        partition by x.id order by e.created_at, length(e.meat_pen_id), e.meat_pen_id, e.id
      ) as slot
    from public.entries e
    left join public.exhibitors x on x.id = e.exhibitor_id
    where e.show_id = p_show_id and e.meat_pen_id is not null
      and e.scratched_at is null
      and lower(coalesce(e.status::text, '')) not in ('scratched', 'removed', 'cancelled', 'canceled', 'withdrawn')
      and not exists (select 1 from public.show_meat_pen_coop_numbers n where n.entry_id = e.id)
  ), existing as materialized (
    select e.exhibitor_id, min(split_part(n.coop_number, ' ', 1)::bigint) as base
    from public.show_meat_pen_coop_numbers n
    join public.entries e on e.id = n.entry_id
    where n.show_id = p_show_id
    group by e.exhibitor_id
  ), entrants as (
    select distinct exhibitor_id, exhibitor_number from unassigned where exhibitor_id is not null
  ), bases as (
    select exhibitor_id, base from existing
    union all
    select x.exhibitor_id, coalesce((select max(base) from existing), 0)
      + row_number() over (order by x.exhibitor_number nulls last, x.exhibitor_id)
    from entrants x where not exists (select 1 from existing e where e.exhibitor_id = x.exhibitor_id)
  ), available as (
    select b.exhibitor_id, label.coop_number,
      row_number() over (partition by b.exhibitor_id order by suffix) as slot
    from bases b
    join entrants x on x.exhibitor_id = b.exhibitor_id
    cross join (values ('A'), ('B')) s(suffix)
    cross join lateral (select b.base::text || ' ' || s.suffix as coop_number) label
    where not exists (
      select 1 from public.show_meat_pen_coop_numbers n
      where n.show_id = p_show_id and n.coop_number = label.coop_number
    )
  ), inserted as (
    insert into public.show_meat_pen_coop_numbers (entry_id, show_id, coop_number)
    select e.id, p_show_id, a.coop_number from unassigned e join available a using (exhibitor_id, slot)
    returning entry_id
  )
  select (select count(*) from unassigned), count(*) into pending, assigned from inserted;

  if pending <> assigned then
    raise exception 'One or more pens need an exhibitor or have no available A/B slot.';
  end if;
  return assigned;
end;
$$;
