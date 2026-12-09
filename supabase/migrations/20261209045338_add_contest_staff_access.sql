alter type public.app_role add value if not exists 'contests_chair';

alter table public.role_assignments
  add column contest_access boolean not null default true;

create unique index if not exists role_assignments_show_id_user_id_role_key
  on public.role_assignments(show_id, user_id, role);

comment on column public.role_assignments.contest_access is
  'For a show secretary (admin), whether the assignment includes contest management. Existing assignments keep access.';

create function show_addons_private.contest_access_restricted(p_show uuid, p_user uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.role_assignments r
    where r.show_id = p_show and r.user_id = p_user and r.role = 'admin'
      and not r.contest_access
  )
  and not coalesce(public.is_super_admin(p_user), false)
  and not exists (select 1 from public.shows s where s.id = p_show and s.owner_user_id = p_user);
$$;

create function public.user_can_manage_show_contests(
  p_show_id uuid, p_user_id uuid default auth.uid()
) returns boolean language sql stable security definer set search_path = '' as $$
  select p_show_id is not null and auth.uid() is not null
    and (p_user_id = auth.uid() or coalesce(public.is_super_admin(auth.uid()), false))
    and not show_addons_private.contest_access_restricted(p_show_id, p_user_id)
    and (
      coalesce(public.user_can_manage_show_settings(p_show_id, p_user_id), false)
      or exists (
        select 1 from public.role_assignments r
        where r.show_id = p_show_id and r.user_id = p_user_id and r.role::text = 'contests_chair'
      )
    );
$$;
revoke all on function public.user_can_manage_show_contests(uuid,uuid) from public,anon;
grant execute on function public.user_can_manage_show_contests(uuid,uuid) to authenticated,service_role;

-- The general staff policies cover regular entries, breeds, and staff.
-- A chair only needs to discover the show, including before publication.
create or replace function public.is_show_staff(p_show_id uuid, uid uuid)
returns boolean language sql stable set search_path = '' as $$
  select public.is_super_admin(uid)
    or exists (select 1 from public.show_role_assignments sra where sra.show_id = p_show_id and sra.user_id = uid)
    or exists (
      select 1 from public.role_assignments ra
      where ra.show_id = p_show_id and ra.user_id = uid and ra.role::text <> 'contests_chair'
    );
$$;

do $$
begin
  if exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'judge_assignments'
      and policyname = 'Users can read judge assignments for their shows'
  ) then
    alter policy "Users can read judge assignments for their shows" on public.judge_assignments
      using (exists (
        select 1 from public.role_assignments ra
        where ra.show_id = judge_assignments.show_id and ra.user_id = auth.uid()
          and ra.role::text <> 'contests_chair'
      ));
  end if;
end;
$$;

-- Historical installations also let show staff create a general approval PIN.
-- A contest assignment alone does not qualify for that workflow.
do $$
declare
  pin_function regprocedure := to_regprocedure('public.regenerate_my_show_staff_approval_pin(uuid)');
  definition text;
  updated text;
begin
  if pin_function is not null then
    definition := pg_get_functiondef(pin_function);
    updated := replace(definition, 'and ra.user_id = v_user_id',
      'and ra.user_id = v_user_id and ra.role::text <> ''contests_chair''');
    if definition = updated then
      raise exception 'Contest access migration did not match the staff approval PIN function.';
    end if;
    execute updated;
  end if;
end;
$$;

create policy shows_select_contests_chair on public.shows for select to authenticated
  using (public.user_can_manage_show_contests(id));

create function show_addons_private.assert_contests(p_show uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not coalesce(public.user_can_manage_show_contests(p_show), false) then
    raise exception 'Contest management permission is required.' using errcode = '42501';
  end if;
  if exists (select 1 from public.shows where id = p_show and (is_locked or finalized_at is not null)) then
    raise exception 'This show is locked or finalized.';
  end if;
end;
$$;

create function show_addons_private.can_assign_staff(p_show uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and (
    public.is_super_admin(auth.uid())
    or exists (select 1 from public.shows where id = p_show and owner_user_id = auth.uid())
    or exists (select 1 from public.role_assignments where show_id = p_show and user_id = auth.uid() and role = 'admin')
  );
$$;

-- A secretary without contests can still assign judging staff, but cannot
-- grant themselves access through a second role or remove the restriction.
create function show_addons_private.guard_contest_role_changes()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (tg_op <> 'INSERT' and old.role::text in ('admin','contests_chair','super_admin')
      and show_addons_private.contest_access_restricted(old.show_id, auth.uid()))
    or (tg_op <> 'DELETE' and new.role::text in ('admin','contests_chair','super_admin')
      and show_addons_private.contest_access_restricted(new.show_id, auth.uid())) then
    raise exception 'Contest access is required to change this staff role.' using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

create trigger guard_contest_role_changes
before insert or update or delete on public.role_assignments
for each row execute function show_addons_private.guard_contest_role_changes();

create or replace function show_addons_private.guard_enabled()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (new.owner_user_id, new.created_by) is distinct from (old.owner_user_id, old.created_by)
    and show_addons_private.contest_access_restricted(old.id, auth.uid()) then
    raise exception 'Contest access is required to change show ownership.' using errcode = '42501';
  end if;
  if new.contests_enabled is distinct from old.contests_enabled then
    perform show_addons_private.assert_contests(old.id);
  end if;
  if new.extras_enabled is distinct from old.extras_enabled then
    perform show_addons_private.assert_secretary(old.id);
  end if;
  return new;
end;
$$;

drop trigger guard_show_addons_enabled on public.shows;
create trigger guard_show_addons_enabled before update of contests_enabled,extras_enabled,owner_user_id,created_by
on public.shows for each row execute function show_addons_private.guard_enabled();

revoke all on function show_addons_private.contest_access_restricted(uuid,uuid),
  show_addons_private.assert_contests(uuid),show_addons_private.can_assign_staff(uuid),
  show_addons_private.guard_contest_role_changes()
  from public,anon,authenticated;

create function public.assign_show_staff_person(
  p_show_id uuid, p_user_id uuid, p_role text, p_exhibitor_id uuid, p_contest_access boolean
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_name text;
begin
  if not coalesce(show_addons_private.can_assign_staff(p_show_id), false) then
    raise exception 'You do not have permission to manage staff roles for this show.' using errcode = '42501';
  end if;
  if p_role is null or p_role not in ('admin','superintendent','reporting_clerk','contests_chair')
    or (p_contest_access is not null and p_role <> 'admin') then
    raise exception 'Invalid staff role.' using errcode = '22023';
  end if;
  if p_exhibitor_id is not null then
    select coalesce(nullif(btrim(concat_ws(' ',first_name,last_name)),''),nullif(btrim(display_name),''))
    into v_name from public.exhibitors where id = p_exhibitor_id and owner_user_id = p_user_id
      and coalesce(is_active,true) and not coalesce(is_merged,false);
    if not found then
      raise exception 'Selected exhibitor does not belong to this account.' using errcode = '22023';
    end if;
  end if;
  insert into public.role_assignments(show_id,user_id,role,exhibitor_id,staff_name,contest_access)
  values (p_show_id,p_user_id,p_role::public.app_role,p_exhibitor_id,v_name,coalesce(p_contest_access,true))
  on conflict (show_id,user_id,role) do update set
    exhibitor_id = coalesce(excluded.exhibitor_id,role_assignments.exhibitor_id),
    staff_name = coalesce(excluded.staff_name,role_assignments.staff_name),
    contest_access = coalesce(p_contest_access,role_assignments.contest_access)
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.assign_show_staff_person(uuid,uuid,text,uuid,boolean) from public,anon;
grant execute on function public.assign_show_staff_person(uuid,uuid,text,uuid,boolean) to authenticated,service_role;

create or replace function public.assign_show_staff_person(
  p_show_id uuid,p_user_id uuid,p_role text,p_exhibitor_id uuid
) returns uuid language sql security invoker set search_path = '' as $$
  select public.assign_show_staff_person(p_show_id,p_user_id,p_role,p_exhibitor_id,null::boolean);
$$;

create or replace function public.remove_show_staff_role(p_assignment_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  assignment public.role_assignments%rowtype;
begin
  select * into assignment from public.role_assignments where id = p_assignment_id for update;
  if not found or not coalesce(show_addons_private.can_assign_staff(assignment.show_id), false) then
    raise exception 'You do not have permission to manage staff roles for this show.' using errcode = '42501';
  end if;
  if assignment.role::text not in ('admin','superintendent','reporting_clerk','contests_chair')
    or (assignment.role = 'admin' and exists (select 1 from public.shows where id = assignment.show_id and owner_user_id = assignment.user_id)) then
    raise exception 'This staff role cannot be removed.' using errcode = '42501';
  end if;
  delete from public.role_assignments where id = p_assignment_id;
end;
$$;
revoke all on function public.remove_show_staff_role(uuid) from public,anon;
grant execute on function public.remove_show_staff_role(uuid) to authenticated,service_role;

-- Preserve the existing registration, stock, pricing and publication logic.
-- Replace only the authorization and the rows exposed to each kind of staff.
do $migration$
declare
  change record;
  definition text;
  updated text;
begin
  for change in select * from (values
    ('catalog(uuid,boolean)',
     'items jsonb;',
     'items jsonb; v_contests boolean := coalesce(public.user_can_manage_show_contests(p_show_id),false); v_extras boolean := coalesce(public.user_can_manage_show_settings(p_show_id),false);'),
    ('catalog(uuid,boolean)',
     'not public.user_can_manage_show_settings(p_show_id)',
     'not (v_contests or v_extras)'),
    ('catalog(uuid,boolean)',
     'Show secretary permission is required.',
     'Show staff permission is required.'),
    ('catalog(uuid,boolean)',
     '(p_admin and o.show_id=p_show_id)',
     '(p_admin and o.show_id=p_show_id and case when o.kind = ''contest'' then v_contests else v_extras end)'),
    ('catalog(uuid,boolean)',
     $old$'contests_enabled',s.contests_enabled or exists(select 1 from jsonb_array_elements(items) i where i->>'kind'='contest'),'extras_enabled',s.extras_enabled,'items',items$old$,
     $new$'can_manage_contests',p_admin and v_contests,'can_manage_extras',p_admin and v_extras,
           'contests_enabled',(not p_admin or v_contests) and (s.contests_enabled or exists(select 1 from jsonb_array_elements(items) i where i->>'kind'='contest')),
           'extras_enabled',(not p_admin or v_extras) and s.extras_enabled,'items',items$new$),
    ('registrations(uuid,uuid)',
     E'\nbegin\n',
     E'\ndeclare\n  v_contests boolean;\n  v_extras boolean;\nbegin\n'),
    ('registrations(uuid,uuid)',
     $old$if not public.user_can_manage_show_settings(p_show_id) then raise exception 'Show secretary permission is required.' using errcode='42501'; end if;$old$,
     $new$v_contests := coalesce(public.user_can_manage_show_contests(p_show_id),false);
       v_extras := coalesce(public.user_can_manage_show_settings(p_show_id),false);
       if not (v_contests or v_extras) then raise exception 'Show staff permission is required.' using errcode='42501'; end if;$new$),
    ('registrations(uuid,uuid)',
     'then r.show_id=p_show_id else c.user_id=p_owner_id end',
     'then r.show_id=p_show_id and (case when r.kind = ''contest'' then v_contests else v_extras end) else c.user_id=p_owner_id end'),
    ('set_enabled(uuid,text,boolean)',
     'perform show_addons_private.assert_secretary(p_show_id);',
     $new$if p_kind = 'contest' then
       perform show_addons_private.assert_contests(p_show_id);
     else
       perform show_addons_private.assert_secretary(p_show_id);
     end if;$new$),
    ('save_offering(uuid,jsonb)',
     'perform show_addons_private.assert_secretary(p_show_id);',
     $new$if p_item->>'kind' = 'contest' then
       perform show_addons_private.assert_contests(p_show_id);
     else
       perform show_addons_private.assert_secretary(p_show_id);
     end if;$new$),
    ('operation(uuid,jsonb,text,timestamptz)', 'assert_secretary(r.show_id)', 'assert_contests(r.show_id)'),
    ('publish_results(uuid,boolean,text)', 'assert_secretary(o.show_id)', 'assert_contests(o.show_id)'),
    ('walkup_context(uuid,bigint)', 'assert_secretary(o.show_id)', 'assert_contests(o.show_id)'),
    ('register_walkup(uuid,uuid,uuid,jsonb,text,text,jsonb)', 'assert_secretary(o.show_id)', 'assert_contests(o.show_id)'),
    ('register_walkup(uuid,uuid,uuid,jsonb,text,text,jsonb)', 'result uuid; total integer;', 'result uuid; total integer; v_created boolean;'),
    ('register_walkup(uuid,uuid,uuid,jsonb,text,text,jsonb)',
     'values(p_request,e.owner_user_id,o.show_id) on conflict(id) do nothing;',
     'values(p_request,e.owner_user_id,o.show_id) on conflict(id) do nothing; v_created := found;'),
    ('register_walkup(uuid,uuid,uuid,jsonb,text,text,jsonb)',
     'result:=show_addons_private.save_registration',
     $new$if not v_created then
       raise exception 'Invalid registration request.' using errcode='42501';
     end if;
     result:=show_addons_private.save_registration$new$),
    ('save_registration(uuid,uuid,uuid,integer,jsonb,text,text,jsonb,uuid,boolean)',
     'assert_secretary(c.show_id)', 'assert_contests(c.show_id)'),
    ('history(uuid)',
     'not public.user_can_manage_show_settings(show)',
     'not coalesce(public.user_can_manage_show_contests(show),false)'),
    ('upload_access(text,boolean)',
     'public.user_can_manage_show_settings(',
     'public.user_can_manage_show_contests(')
  ) as changes(signature, old_text, new_text)
  loop
    definition := pg_get_functiondef(('show_addons_private.' || change.signature)::regprocedure);
    updated := replace(definition, change.old_text, change.new_text);
    if updated = definition then
      raise exception 'Contest access migration did not match %.', change.signature;
    end if;
    execute updated;
  end loop;
end;
$migration$;

-- The exhibitor RPC always uses cart-owner authorization. Keep the internal
-- staff flag callable only by the trusted walk-up flow.
alter function public.save_contest_registration(uuid,uuid,uuid,integer,jsonb,text,text,jsonb,uuid) security definer;
revoke all on function show_addons_private.save_registration(uuid,uuid,uuid,integer,jsonb,text,text,jsonb,uuid,boolean)
  from public,anon,authenticated;

notify pgrst, 'reload schema';
