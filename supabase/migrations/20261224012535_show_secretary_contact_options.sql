create schema if not exists show_staff_private;
revoke all on schema show_staff_private from public, anon, authenticated;
grant usage on schema show_staff_private to authenticated, service_role;

create function show_staff_private.contact_assignments(p_show_id uuid)
returns table (
  assignment_id uuid,
  assigned_at timestamptz,
  role_name text,
  name text,
  address text,
  email text,
  phone text,
  arba_number text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not (
    public.is_super_admin(auth.uid())
    or exists (
      select 1
      from public.shows s
      where s.id = p_show_id
        and s.owner_user_id = auth.uid()
    )
    or exists (
      select 1
      from public.role_assignments ra
      where ra.user_id = auth.uid()
        and (
          ra.role = 'super_admin'
          or (
            ra.show_id = p_show_id
            and ra.role in ('admin', 'superintendent', 'reporting_clerk')
          )
        )
    )
  ) then
    raise exception 'You do not have permission to view role contact defaults for this show.'
      using errcode = '42501';
  end if;

  return query
  select
    ra.id,
    ra.created_at,
    ra.role::text,
    coalesce(
      nullif(btrim(ra.staff_name), ''),
      nullif(btrim(e.display_name), ''),
      nullif(btrim(e.showing_name), ''),
      nullif(btrim(concat_ws(' ', e.first_name, e.last_name)), ''),
      nullif(btrim(u.raw_user_meta_data ->> 'full_name'), ''),
      nullif(btrim(u.raw_user_meta_data ->> 'name'), ''),
      nullif(btrim(u.email), '')
    ),
    nullif(
      btrim(concat_ws(
        E'\n',
        nullif(btrim(e.address_line1), ''),
        nullif(btrim(e.address_line2), ''),
        nullif(btrim(concat_ws(' ', e.city, e.state, e.zip)), '')
      )),
      ''
    ),
    coalesce(nullif(btrim(e.email), ''), nullif(btrim(u.email), '')),
    nullif(btrim(e.phone), ''),
    nullif(btrim(e.arba_number), '')
  from public.role_assignments ra
  left join public.profiles p on p.id = ra.user_id
  left join lateral (
    select ex.*
    from public.exhibitors ex
    where ex.owner_user_id = ra.user_id
      and coalesce(ex.is_active, true)
      and not coalesce(ex.is_merged, false)
    order by
      case when ex.id = ra.exhibitor_id then 0 else 1 end,
      case when ex.id = p.primary_exhibitor_id then 0 else 1 end,
      case when ex.type::text = 'adult' then 0 else 1 end,
      ex.updated_at desc nulls last,
      ex.created_at desc nulls last
    limit 1
  ) e on true
  left join auth.users u on u.id = ra.user_id
  where ra.show_id = p_show_id
    and ra.role in ('admin', 'superintendent');
end;
$$;

revoke all on function show_staff_private.contact_assignments(uuid) from public, anon;
grant execute on function show_staff_private.contact_assignments(uuid)
  to authenticated, service_role;

-- Keep the existing defaults for closeout while sharing contact resolution.
create or replace function public.show_role_contact_defaults(p_show_id uuid)
returns table (
  secretary_name text,
  secretary_address text,
  secretary_email text,
  secretary_phone text,
  superintendent_name text,
  superintendent_arba_number text
)
language sql
stable
security invoker
set search_path = ''
as $$
  with assigned_contacts as (
    select distinct on (c.role_name) c.*
    from show_staff_private.contact_assignments(p_show_id) c
    order by c.role_name, c.assigned_at desc, c.assignment_id desc
  )
  select
    (select name from assigned_contacts where role_name = 'admin'),
    (select address from assigned_contacts where role_name = 'admin'),
    (select email from assigned_contacts where role_name = 'admin'),
    (select phone from assigned_contacts where role_name = 'admin'),
    (select name from assigned_contacts where role_name = 'superintendent'),
    (select arba_number from assigned_contacts where role_name = 'superintendent');
$$;

create function public.show_secretary_contact_options(p_show_id uuid)
returns table (assignment_id uuid, name text, address text, email text, phone text)
language sql
stable
security invoker
set search_path = ''
as $$
  select c.assignment_id, c.name, c.address, c.email, c.phone
  from show_staff_private.contact_assignments(p_show_id) c
  where c.role_name = 'admin'
  order by c.assigned_at asc nulls last, c.assignment_id asc;
$$;

revoke all on function public.show_secretary_contact_options(uuid) from public, anon;
grant execute on function public.show_secretary_contact_options(uuid)
  to authenticated, service_role;

notify pgrst, 'reload schema';
