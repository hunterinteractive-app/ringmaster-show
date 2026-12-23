-- Use the same hosting owner as the Houston meat-pen breed policy. Deferred
-- tattoo registration identifies shows that use stable meat-pen entries.
create function public.meat_pen_coop_printing_enabled(p_show_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
    and exists (
      select 1 from public.shows s
      join meat_pens_private.enabled_shows en on en.show_id = s.id
      where s.id = p_show_id
        and s.owner_user_id = 'bca983ed-59ac-4615-a9a7-a2ce56d3d8e8'::uuid
    )
    and (
      coalesce(public.user_can_manage_show(p_show_id, auth.uid()), false)
      or coalesce(public.user_can_manage_entries(p_show_id, auth.uid()), false)
    );
$$;
revoke all on function public.meat_pen_coop_printing_enabled(uuid) from public, anon, authenticated;
grant execute on function public.meat_pen_coop_printing_enabled(uuid) to authenticated;

alter policy "Show staff can read meat pen coop numbers"
on public.show_meat_pen_coop_numbers
using (public.meat_pen_coop_printing_enabled(show_id));

create or replace function public.assign_show_meat_pen_coop_numbers(p_show_id uuid)
returns integer language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not coalesce(public.user_can_manage_entries(p_show_id, auth.uid()), false) then
    raise exception 'Show entry management permission is required.' using errcode = '42501';
  end if;
  perform 1 from public.shows where id = p_show_id for update;
  if not public.meat_pen_coop_printing_enabled(p_show_id) then
    raise exception 'Sequential meat pen coop numbers are unavailable for this show.' using errcode = '42501';
  end if;
  return meat_pens_private.assign_coop_numbers(p_show_id);
end;
$$;

notify pgrst, 'reload schema';
