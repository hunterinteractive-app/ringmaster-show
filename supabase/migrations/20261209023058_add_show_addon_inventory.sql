alter table show_addons_private.offerings
  add column max_available_quantity integer,
  add constraint addon_inventory_limit
    check (max_available_quantity is null or (kind = 'extra' and max_available_quantity >= 0));

-- Plain drafts hold no inventory across carts. Within a cart, all its
-- selections count together. Active checkout holds stay in force until the
-- payment flow releases them or turns them into a submitted order.
create function show_addons_private.inventory_used(
  p_offering_id uuid, p_cart_id uuid default null, p_selection_id uuid default null
) returns bigint language sql stable set search_path = '' as $$
  select coalesce(sum(s.quantity), 0)
  from show_addons_private.selections s
  join public.entry_carts c on c.id = s.cart_id
  where s.offering_id = p_offering_id and s.id is distinct from p_selection_id
    and (
      c.status = 'submitted'
      or (c.status = 'active' and (c.active_payment_session_id is not null or c.id = p_cart_id))
    );
$$;

revoke all on function show_addons_private.inventory_used(uuid,uuid,uuid)
  from public, anon, authenticated;

do $migration$
declare
  definition text;
  updated text;
begin
  definition := pg_get_functiondef('show_addons_private.catalog(uuid,boolean)'::regprocedure);
  updated := replace(definition, $old$to_jsonb(o)||jsonb_build_object(
$old$, $new$to_jsonb(o)||jsonb_build_object(
      'remaining_quantity',case when o.max_available_quantity is not null then
        greatest(0, o.max_available_quantity - show_addons_private.inventory_used(o.id)) end,
$new$);
  if updated = definition then raise exception 'Add-on catalog projection was not found'; end if;
  execute updated;

  definition := pg_get_functiondef('show_addons_private.save_offering(uuid,jsonb)'::regprocedure);
  updated := replace(definition, $old$existing show_addons_private.offerings%rowtype;
$old$, $new$existing show_addons_private.offerings%rowtype;
  inventory_limit integer;
  committed_quantity bigint;
$new$);
  if updated = definition then raise exception 'Add-on offering variables were not found'; end if;
  definition := updated;

  updated := replace(definition, $old$  insert into show_addons_private.offerings($old$, $new$  if p_item ? 'max_available_quantity' and p_item->'max_available_quantity' <> 'null'::jsonb then
    if p_item->>'kind' <> 'extra'
      or jsonb_typeof(p_item->'max_available_quantity') <> 'number'
      or (p_item->>'max_available_quantity') !~ '^[0-9]{1,10}$'
      or (p_item->>'max_available_quantity')::bigint > 2147483647 then
      raise exception 'Enter a whole number of available units, or leave the limit blank.';
    end if;
    inventory_limit := (p_item->>'max_available_quantity')::integer;
    committed_quantity := show_addons_private.inventory_used(v_id);
    if inventory_limit < committed_quantity then
      raise exception 'Enter at least %. That many are already sold or held in checkout.', committed_quantity;
    end if;
  end if;
  insert into show_addons_private.offerings(max_available_quantity,$new$);
  if updated = definition then raise exception 'Add-on offering insert was not found'; end if;
  definition := updated;

  updated := replace(definition, $old$values(v_id,p_show_id,$old$,
    $new$values(inventory_limit,v_id,p_show_id,$new$);
  if updated = definition then raise exception 'Add-on offering values were not found'; end if;
  definition := updated;

  updated := replace(definition, $old$on conflict(id) do update set name=excluded.name,$old$,
    $new$on conflict(id) do update set
    max_available_quantity=case when p_item ? 'max_available_quantity'
      then excluded.max_available_quantity else offerings.max_available_quantity end,
    name=excluded.name,$new$);
  if updated = definition then raise exception 'Add-on offering update was not found'; end if;
  execute updated;

  -- Both selection editing and every checkout path already serialize on the
  -- offering row before calling this validator.
  definition := pg_get_functiondef('show_addons_private.validate_registration_limits(public.entry_carts,show_addons_private.offerings,uuid,integer,jsonb,uuid)'::regprocedure);
  updated := replace(definition, $old$  if p_offer.kind<>'contest' then return; end if;$old$,
    $new$  if p_offer.kind = 'extra' then
    if p_offer.max_available_quantity is not null then
      used := show_addons_private.inventory_used(p_offer.id, p_cart.id, p_id);
      if used + p_quantity > p_offer.max_available_quantity then
        if used >= p_offer.max_available_quantity then
          raise exception '% is sold out.', p_offer.name;
        end if;
        raise exception 'Only % remaining for %.', p_offer.max_available_quantity - used, p_offer.name;
      end if;
    end if;
    return;
  end if;$new$);
  if updated = definition then raise exception 'Add-on limit validation was not found'; end if;
  execute updated;
end;
$migration$;

notify pgrst, 'reload schema';
