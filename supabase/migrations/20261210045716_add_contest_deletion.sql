alter table show_addons_private.offerings
  drop constraint deleted_addon_disabled,
  add constraint deleted_offering_disabled check (deleted_at is null or not enabled);

create or replace function show_addons_private.guard_deleted_offering()
returns trigger language plpgsql security invoker set search_path = '' as $$
begin
  if old.deleted_at is null then return new; end if;
  if old.kind = 'contest' then
    -- Staff may still publish or reopen results for completed registrations.
    if new.results_published_at is distinct from old.results_published_at
      and (to_jsonb(new) - array['results_published_at', 'updated_at'])
        = (to_jsonb(old) - array['results_published_at', 'updated_at']) then
      return new;
    end if;
    raise exception 'This contest has been deleted. Reload the contest list.';
  end if;
  raise exception 'This add-on has been deleted. Reload the add-on list.';
end;
$$;

create function show_addons_private.delete_contest(p_show_id uuid, p_offering_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  offering show_addons_private.offerings%rowtype;
begin
  perform show_addons_private.assert_contests(p_show_id);
  select * into offering from show_addons_private.offerings
    where id = p_offering_id and show_id = p_show_id and kind = 'contest' for update;
  if not found then raise exception 'Contest not found.'; end if;
  if offering.deleted_at is not null then return; end if;

  if exists (
    select 1 from show_addons_private.selections s
    join public.entry_carts c on c.id = s.cart_id
    where s.offering_id = offering.id
      and c.status = 'active' and c.active_payment_session_id is not null
  ) then
    raise exception 'This contest has a checkout in progress. Try again when it finishes.';
  end if;

  update show_addons_private.offerings
    set enabled = false, deleted_at = now(), deleted_by = auth.uid(), updated_at = now()
    where id = offering.id;
end;
$$;

create function public.delete_show_contest(p_show_id uuid, p_offering_id uuid)
returns void language sql security invoker set search_path = '' as $$
  select show_addons_private.delete_contest(p_show_id, p_offering_id);
$$;

-- Results management still needs the offering settings for submitted entries.
create function show_addons_private.archived_contests(p_show_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_jsonb(o) order by lower(o.name), o.id), '[]'::jsonb)
  from show_addons_private.offerings o
  where o.show_id = p_show_id and o.kind = 'contest' and o.deleted_at is not null
    and auth.uid() is not null and public.user_can_manage_show_contests(p_show_id)
    and exists (
      select 1 from show_addons_private.selections s
      join public.entry_carts c on c.id = s.cart_id and c.status = 'submitted'
      where s.offering_id = o.id
    );
$$;

create or replace function public.get_show_addons(p_show_id uuid, p_admin boolean default false)
returns jsonb language sql security invoker set search_path = '' as $$
  select show_addons_private.catalog(p_show_id, p_admin) ||
    case when p_admin then jsonb_build_object(
      'archived_contests', show_addons_private.archived_contests(p_show_id)
    ) else '{}'::jsonb end;
$$;

revoke all on function public.delete_show_contest(uuid, uuid),
  show_addons_private.delete_contest(uuid, uuid),
  show_addons_private.archived_contests(uuid) from public, anon;
grant execute on function public.delete_show_contest(uuid, uuid),
  show_addons_private.delete_contest(uuid, uuid),
  show_addons_private.archived_contests(uuid) to authenticated;
notify pgrst, 'reload schema';
