-- Membership renewals are priced add-on selections. The cart's existing
-- checkout, receipts, and balance machinery continue to own payment state.
alter table show_addons_private.offerings
  add column isrba_membership boolean not null default false,
  add constraint isrba_membership_offering check (
    not isrba_membership or (
      kind = 'extra' and use_show_entry_dates and not requires_animal_entry
      and animal_selection = 'none' and max_available_quantity is null
    )
  );

create unique index one_isrba_renewal_per_show
  on show_addons_private.offerings(show_id)
  where isrba_membership and deleted_at is null;

create function show_addons_private.isrba_renewal_data(
  p_cart public.entry_carts, p_data jsonb
) returns jsonb language plpgsql set search_path = '' as $$
declare
  plan text := p_data->>'plan';
  duration integer;
  membership_year integer;
  local_date date := (now() at time zone 'America/Indiana/Indianapolis')::date;
  annual_cents integer;
  expected_adults integer;
  adult_count integer := 0;
  youth_count integer := 0;
  person jsonb;
  profile public.exhibitors%rowtype;
  member_ids uuid[] := '{}';
  members jsonb := '[]';
  arba text;
  birthday_text text;
  birthday date;
  is_youth boolean;
  mailing_address text := btrim(coalesce(p_data->>'mailing_address', ''));
  phone text := btrim(coalesce(p_data->>'phone', ''));
  email text := btrim(coalesce(p_data->>'email', ''));
begin
  if coalesce(plan, '') not in ('adult', 'couple', 'youth', 'family', 'lifetime')
    or coalesce(p_data->>'years', '') !~ '^[1-6]$' then
    raise exception 'Choose a membership type and a term from one to six years.';
  end if;
  duration := (p_data->>'years')::integer;
  if plan = 'lifetime' and duration <> 1 then
    raise exception 'Lifetime membership is a one-time purchase.';
  end if;
  if jsonb_typeof(p_data->'members') is distinct from 'array' then
    raise exception 'Choose the household members to renew.';
  end if;
  if jsonb_array_length(p_data->'members') not between 1 and 50 then
    raise exception 'Choose between one and fifty household members to renew.';
  end if;
  if length(mailing_address) not between 1 and 500 or length(phone) not between 1 and 40
    or length(email) > 254 or (email <> '' and email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') then
    raise exception 'Enter a mailing address, phone number, and a valid email if provided.';
  end if;
  if p_data->'confirmed' is distinct from 'true'::jsonb then
    raise exception 'Confirm that you are authorized to renew for the selected members.';
  end if;

  select extract(year from start_date)::integer into membership_year
    from public.shows where id = p_cart.show_id;
  if membership_year is null then
    raise exception 'Set the show start date before offering membership renewals.';
  end if;
  if coalesce((select lower(currency) from public.show_fee_settings where show_id = p_cart.show_id), 'usd') <> 'usd' then
    raise exception 'ISRBA membership renewals require a show priced in USD.';
  end if;

  for person in select value from jsonb_array_elements(p_data->'members') loop
    if coalesce(person->>'exhibitor_id', '') !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
      or jsonb_typeof(person->'youth') is distinct from 'boolean' then
      raise exception 'Choose a household member for each renewal.';
    end if;
    select * into profile from public.exhibitors
      where id = (person->>'exhibitor_id')::uuid
        and owner_user_id = p_cart.user_id and is_active;
    if not found then
      raise exception 'Choose an active exhibitor from this household.' using errcode = '42501';
    end if;
    if profile.id = any(member_ids) then
      raise exception 'Each member can be listed only once on a renewal.';
    end if;
    member_ids := array_append(member_ids, profile.id);
    is_youth := (person->>'youth')::boolean;
    birthday := null;
    if is_youth then
      birthday_text := coalesce(profile.birth_date::text, nullif(person->>'birthdate', ''), '');
      if birthday_text !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        raise exception 'Enter a birth date for each youth member.';
      end if;
      birthday := birthday_text::date;
      if birthday > local_date or extract(year from age(greatest(local_date, make_date(membership_year, 1, 1)), birthday)) > 18 then
        raise exception 'Youth memberships are available through age 18.';
      end if;
      youth_count := youth_count + 1;
    else
      adult_count := adult_count + 1;
    end if;
    arba := btrim(coalesce(nullif(person->>'arba_number', ''), profile.arba_number::text, ''));
    if length(arba) > 64 or (is_youth and arba = '') then
      raise exception 'Enter a valid ARBA number for each youth member.';
    end if;
    members := members || jsonb_build_array(jsonb_build_object(
      'exhibitor_id', profile.id, 'name', coalesce(nullif(btrim(profile.display_name), ''), profile.showing_name),
      'youth', is_youth, 'birthdate', birthday, 'arba_number', arba
    ));
  end loop;

  expected_adults := case plan when 'youth' then 0 when 'couple' then 2 when 'family' then 2 else 1 end;
  if adult_count <> expected_adults
    or (plan = 'youth' and youth_count <> 1)
    or (plan = 'family' and youth_count < 1)
    or (plan not in ('youth', 'family') and youth_count <> 0) then
    raise exception 'Choose the required members for this membership type.';
  end if;

  annual_cents := case plan when 'adult' then 1000 when 'couple' then 1500
    when 'youth' then 800 when 'family' then 1500 + 500 * youth_count else 15000 end;

  return jsonb_build_object(
    'program', 'isrba', 'plan', plan, 'years', duration,
    'membership_year', membership_year,
    'expires_on', case when plan <> 'lifetime' then make_date(membership_year + duration - 1, 12, 31) end,
    'total_cents', annual_cents * duration,
    'members', members, 'mailing_address', mailing_address, 'phone', phone, 'email', email, 'confirmed', true
  );
end;
$$;

create function show_addons_private.validate_isrba_renewal_limit(
  p_cart public.entry_carts, p_quantity integer, p_data jsonb, p_selection_id uuid
) returns void language plpgsql set search_path = '' as $$
begin
  if p_quantity is distinct from 1 then
    raise exception 'Add each membership renewal separately.';
  end if;
  -- The shared save and checkout validators hold the offering lock. Other
  -- households' abandoned drafts do not reserve a membership.
  if exists (
    select 1
    from show_addons_private.selections x
    join public.entry_carts c on c.id = x.cart_id
    where x.show_id = p_cart.show_id and x.id is distinct from p_selection_id
      and x.kind = 'extra' and x.registration_data->>'program' = 'isrba'
      and (c.id = p_cart.id or (c.status = 'active' and c.active_payment_session_id is not null)
        or (c.status = 'submitted' and c.payment_status is distinct from 'refunded'))
      and exists (
        select 1
        from jsonb_array_elements(x.registration_data->'members') prior
        join jsonb_array_elements(p_data->'members') chosen
          on prior->>'exhibitor_id' = chosen->>'exhibitor_id'
      )
  ) then
    raise exception 'One of these members already has a renewal in the cart or on an order for this show.';
  end if;
end;
$$;

-- Keep the integration in the existing paths, including older clients and
-- checkout finalization. Assert each insertion point against the prior schema.
do $migration$
declare
  change record;
  definition text;
  updated text;
begin
  for change in select * from (values
    ('catalog(uuid,boolean)', 'to_jsonb(o)||jsonb_build_object(',
      $sql$to_jsonb(o)||jsonb_build_object(
      'membership_year',case when o.isrba_membership then extract(year from s.start_date)::integer end,$sql$),
    ('save_offering(uuid,jsonb)', 'insert into show_addons_private.offerings(max_available_quantity,',
      $sql$if existing.id is not null and p_item ? 'isrba_membership'
        and (p_item->>'isrba_membership')::boolean is distinct from existing.isrba_membership then
        raise exception 'An existing add-on cannot change its membership type.';
      end if;
      if coalesce((p_item->>'isrba_membership')::boolean, existing.isrba_membership, false)
        and coalesce((select lower(currency) from public.show_fee_settings where show_id = p_show_id), 'usd') <> 'usd' then
        raise exception 'ISRBA membership renewals require a show priced in USD.';
      end if;
      insert into show_addons_private.offerings(isrba_membership,max_available_quantity,$sql$),
    ('save_offering(uuid,jsonb)', 'values(inventory_limit,v_id,p_show_id,',
      $sql$values(coalesce((p_item->>'isrba_membership')::boolean, existing.isrba_membership, false),inventory_limit,v_id,p_show_id,$sql$),
    ('registration_data(public.entry_carts,show_addons_private.offerings,uuid,jsonb,text)',
      $sql$if p_offer.kind<>'contest' then$sql$,
      $sql$if p_offer.isrba_membership then return show_addons_private.isrba_renewal_data(p_cart,d); end if;
  if p_offer.kind<>'contest' then$sql$),
    ('save_registration(uuid,uuid,uuid,integer,jsonb,text,text,jsonb,uuid,boolean)',
      'carrier,p_quantity,o.price_cents,o.name,o.kind',
      $sql$carrier,p_quantity,case when o.isrba_membership then (data->>'total_cents')::integer else o.price_cents end,o.name,o.kind$sql$),
    ('validate_registration_limits(public.entry_carts,show_addons_private.offerings,uuid,integer,jsonb,uuid)',
      '  select coalesce(sum(x.quantity),0) into used',
      $sql$  if p_offer.isrba_membership then
    perform show_addons_private.validate_isrba_renewal_limit(p_cart,p_quantity,p_data,p_id);
    return;
  end if;
  select coalesce(sum(x.quantity),0) into used$sql$),
    ('validate_cart(uuid)',
      '    perform show_addons_private.registration_data(c,o,r.exhibitor_id,r.registration_data,r.division);',
      $sql$    if o.isrba_membership then
      if (show_addons_private.isrba_renewal_data(c,r.registration_data)->>'total_cents')::integer is distinct from r.unit_price_cents
        or (r.registration_data->>'membership_year')::integer is distinct from (
          select extract(year from start_date)::integer from public.shows where id=c.show_id
        ) then
        raise exception 'The renewal price or year has changed. Edit the membership renewal before checking out.';
      end if;
    else
      perform show_addons_private.registration_data(c,o,r.exhibitor_id,r.registration_data,r.division);
    end if;$sql$)
  ) as changes(signature, before, after)
  loop
    definition := pg_get_functiondef(('show_addons_private.' || change.signature)::regprocedure);
    updated := replace(definition, change.before, change.after);
    if updated = definition then
      raise exception 'Membership integration point missing in %', change.signature;
    end if;
    execute updated;
  end loop;
end;
$migration$;

revoke all on function
  show_addons_private.isrba_renewal_data(public.entry_carts,jsonb),
  show_addons_private.validate_isrba_renewal_limit(public.entry_carts,integer,jsonb,uuid)
from public, anon, authenticated;

notify pgrst, 'reload schema';
