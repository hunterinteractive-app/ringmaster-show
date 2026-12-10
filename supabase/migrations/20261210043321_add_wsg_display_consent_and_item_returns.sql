alter table show_addons_private.selections
  add constraint show_addon_wsg_display_consent_boolean check (
    not (registration_data ? 'wsg_display_allowed')
    or jsonb_typeof(registration_data->'wsg_display_allowed') = 'boolean'
  );

create table show_addons_private.wsg_item_return_receipts (
  id uuid primary key default gen_random_uuid(),
  offering_id uuid not null references show_addons_private.offerings(id) on delete cascade,
  exhibitor_id uuid not null references public.exhibitors(id),
  selection_ids uuid[] not null check (cardinality(selection_ids) > 0),
  typed_signature text not null check (char_length(btrim(typed_signature)) between 1 and 200),
  signed_at timestamptz not null default now(),
  recorded_by uuid references auth.users(id) on delete set null
);
create index wsg_return_receipts_offering_exhibitor
  on show_addons_private.wsg_item_return_receipts(offering_id, exhibitor_id);
alter table show_addons_private.wsg_item_return_receipts enable row level security;
revoke all on show_addons_private.wsg_item_return_receipts from public, anon, authenticated;

-- Include disqualified items. A checked-in item still needs a handoff if it
-- was later marked absent or withdrawn.
create function show_addons_private.wsg_return_items(p_offering uuid)
returns table (
  selection_id uuid, exhibitor_id uuid, exhibitor_name text, exhibitor_number text,
  category text, project_title text, signed_at timestamptz, typed_signature text
)
language sql stable set search_path = '' as $$
  select s.id, s.exhibitor_id, coalesce(nullif(e.showing_name, ''), e.display_name),
    e.exhibitor_number::text, s.registration_data->>'category',
    s.registration_data->>'project_title', receipt.signed_at, receipt.typed_signature
  from show_addons_private.selections s
  join public.entry_carts c on c.id = s.cart_id and c.status = 'submitted'
  join public.exhibitors e on e.id = s.exhibitor_id
  left join show_addons_private.contest_operations ops on ops.selection_id = s.id
  left join show_addons_private.wsg_item_return_receipts receipt
    on receipt.offering_id = s.offering_id and receipt.exhibitor_id = s.exhibitor_id
    and s.id = any(receipt.selection_ids)
  where s.offering_id = p_offering
    and (
      receipt.id is not null or (
        coalesce(ops.approval_status,
          case when s.config_snapshot->>'requires_approval' = 'true'
          then 'pending' else 'accepted' end) = 'accepted'
        and (coalesce(ops.checked_in, false) or
          coalesce(ops.result->>'status', 'pending') not in ('absent', 'withdrawn'))
      )
    )
  order by e.exhibitor_number, s.created_at, s.id;
$$;

create function show_addons_private.get_wsg_item_returns(p_offering uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from show_addons_private.offerings o
    where o.id = p_offering and show_addons_private.is_wsg(o)
      and public.user_can_manage_show_contests(o.show_id)
  ) then
    raise exception 'Contest management permission is required.' using errcode = '42501';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(item))
    from show_addons_private.wsg_return_items(p_offering) item), '[]'::jsonb);
end;
$$;

create function show_addons_private.sign_wsg_item_return(
  p_offering uuid, p_exhibitor uuid, p_selection_ids uuid[], p_signature text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  offering show_addons_private.offerings%rowtype;
  pending_ids uuid[];
  requested_ids uuid[];
  signature text := btrim(coalesce(p_signature, ''));
begin
  select * into offering from show_addons_private.offerings
    where id = p_offering for update;
  if auth.uid() is null or not coalesce(show_addons_private.is_wsg(offering), false)
    or not coalesce(public.user_can_manage_show_contests(offering.show_id), false) then
    raise exception 'Contest management permission is required.' using errcode = '42501';
  end if;
  if char_length(signature) not between 1 and 200 then
    raise exception 'Enter the exhibitor’s typed signature.';
  end if;
  if coalesce(cardinality(p_selection_ids), 0) = 0 then
    raise exception 'Select an exhibitor with items to sign for.';
  end if;
  select array_agg(id order by id) into requested_ids from unnest(p_selection_ids) id;
  if exists (
    select 1 from show_addons_private.wsg_item_return_receipts r
    where r.offering_id = p_offering and r.exhibitor_id = p_exhibitor
      and r.selection_ids = requested_ids and r.typed_signature = signature
  ) then
    return;
  end if;
  select array_agg(item.selection_id order by item.selection_id) into pending_ids
    from show_addons_private.wsg_return_items(p_offering) item
    where item.exhibitor_id = p_exhibitor and item.signed_at is null;
  if pending_ids is distinct from requested_ids then
    raise exception 'The items awaiting return changed. Reload the list before signing.';
  end if;

  insert into show_addons_private.wsg_item_return_receipts(
    offering_id, exhibitor_id, selection_ids, typed_signature, recorded_by
  ) values (p_offering, p_exhibitor, pending_ids, signature, auth.uid());
end;
$$;

create function public.get_wsg_item_returns(p_offering uuid)
returns jsonb language sql security invoker set search_path = '' as $$
  select show_addons_private.get_wsg_item_returns(p_offering);
$$;

create function public.sign_wsg_item_return(
  p_offering uuid, p_exhibitor uuid, p_selection_ids uuid[], p_signature text
)
returns void language sql security invoker set search_path = '' as $$
  select show_addons_private.sign_wsg_item_return(p_offering, p_exhibitor, p_selection_ids, p_signature);
$$;

revoke all on function show_addons_private.wsg_return_items(uuid)
  from public, anon, authenticated;
revoke all on function public.get_wsg_item_returns(uuid),
  public.sign_wsg_item_return(uuid, uuid, uuid[], text),
  show_addons_private.get_wsg_item_returns(uuid),
  show_addons_private.sign_wsg_item_return(uuid, uuid, uuid[], text)
  from public, anon;
grant execute on function public.get_wsg_item_returns(uuid),
  public.sign_wsg_item_return(uuid, uuid, uuid[], text),
  show_addons_private.get_wsg_item_returns(uuid),
  show_addons_private.sign_wsg_item_return(uuid, uuid, uuid[], text)
  to authenticated;
notify pgrst, 'reload schema';
