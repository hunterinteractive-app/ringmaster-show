set lock_timeout = '5s';

alter table public.pending_licenses
  add column stripe_unlimited_years integer
    check (stripe_unlimited_years between 1 and 999999);

create function public.fulfill_stripe_license_purchase(
  p_session_id text,
  p_email text,
  p_secretary_name text,
  p_user_id uuid,
  p_plan text,
  p_quantity integer
) returns jsonb
language plpgsql
security invoker
set search_path = ''
set timezone = 'UTC'
as $function$
declare
  purchase public.processed_stripe_sessions%rowtype;
  v_tokens integer;
  v_unlimited_years integer;
  v_multi_club boolean;
  v_purchased_at timestamptz := now();
begin
  if p_plan is null or p_plan not in ('single_show', 'four_shows', 'unlimited', 'multi_club')
      or p_quantity is null or p_quantity not between 1 and 999999 then
    raise exception 'Invalid Stripe license plan or quantity' using errcode = '22023';
  end if;

  v_tokens := case p_plan when 'single_show' then p_quantity when 'four_shows' then 4 * p_quantity else 0 end;
  v_unlimited_years := case when p_plan = 'unlimited' then p_quantity end;
  v_multi_club := p_plan = 'multi_club';

  -- Share the lock used by the authenticated claim path.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_email, 261026));

  insert into public.processed_stripe_sessions (stripe_session_id, secretary_email, matched_user_id, matched_plan)
  values (p_session_id, p_email, p_user_id, p_plan)
  on conflict (stripe_session_id) do nothing
  returning * into purchase;

  if not found then
    select * into strict purchase from public.processed_stripe_sessions
    where stripe_session_id = p_session_id;
    return to_jsonb(purchase);
  end if;

  if p_user_id is null then
    insert into public.pending_licenses (
      email, secretary_name, stripe_session_id, purchased_show_days, unlimited_access,
      unlimited_expires_at, stripe_unlimited_years, can_change_host_club, created_at
    ) values (
      p_email, p_secretary_name, p_session_id, v_tokens, v_unlimited_years is not null,
      v_purchased_at + make_interval(years => v_unlimited_years), v_unlimited_years,
      v_multi_club, v_purchased_at
    );
  else
    insert into public.account_license_balances as balance (
      user_id, purchased_show_days, unlimited_access, unlimited_active, unlimited_expires_at,
      can_change_host_club, secretary_name, secretary_email, updated_at
    ) values (
      p_user_id, v_tokens, v_unlimited_years is not null, v_unlimited_years is not null,
      v_purchased_at + make_interval(years => v_unlimited_years), v_multi_club,
      p_secretary_name, p_email, v_purchased_at
    )
    on conflict (user_id) do update set
      purchased_show_days = balance.purchased_show_days + excluded.purchased_show_days,
      unlimited_access = balance.unlimited_access or excluded.unlimited_access,
      unlimited_active = balance.unlimited_active or excluded.unlimited_active,
      unlimited_expires_at = case
        when v_unlimited_years is null then balance.unlimited_expires_at
        when (balance.unlimited_access or balance.unlimited_active) and balance.unlimited_expires_at is null then null
        else greatest(v_purchased_at, balance.unlimited_expires_at) + make_interval(years => v_unlimited_years)
      end,
      can_change_host_club = balance.can_change_host_club or excluded.can_change_host_club,
      secretary_name = excluded.secretary_name,
      secretary_email = excluded.secretary_email,
      updated_at = v_purchased_at;
  end if;

  return to_jsonb(purchase);
end;
$function$;

revoke all on function public.fulfill_stripe_license_purchase(text, text, text, uuid, text, integer)
  from public, anon, authenticated;
grant execute on function public.fulfill_stripe_license_purchase(text, text, text, uuid, text, integer)
  to service_role;

-- The authenticated wrapper verifies email ownership and serializes claims before calling this worker.
create or replace function convention_sale_private.claim_pending_licenses(
  p_user_id uuid,
  p_email text
) returns integer
language plpgsql
security definer
set search_path = ''
set timezone = 'UTC'
as $function$
declare
  rec record;
  v_claimed_count integer := 0;
begin
  for rec in
    select * from public.pending_licenses
    where lower(email) = lower(p_email) and claimed_at is null
    order by created_at, id
    for update
  loop
    insert into public.account_license_balances as balance (
      user_id, purchased_show_days, unlimited_access, unlimited_active, unlimited_expires_at,
      can_change_host_club, secretary_license_expires_at, updated_at
    ) values (
      p_user_id, coalesce(rec.purchased_show_days, 0), coalesce(rec.unlimited_access, false),
      coalesce(rec.unlimited_access, false), rec.unlimited_expires_at, coalesce(rec.can_change_host_club, false),
      case when rec.can_change_host_club then rec.secretary_license_expires_at end, now()
    )
    on conflict (user_id) do update set
      purchased_show_days = balance.purchased_show_days + excluded.purchased_show_days,
      unlimited_access = balance.unlimited_access or excluded.unlimited_access,
      unlimited_active = balance.unlimited_active or excluded.unlimited_active,
      unlimited_expires_at = case
        when not excluded.unlimited_access then balance.unlimited_expires_at
        when (balance.unlimited_access or balance.unlimited_active) and balance.unlimited_expires_at is null then null
        when rec.stripe_unlimited_years is not null then
          greatest(rec.created_at, balance.unlimited_expires_at) + make_interval(years => rec.stripe_unlimited_years)
        else greatest(rec.unlimited_expires_at, balance.unlimited_expires_at)
      end,
      secretary_license_expires_at = case
        when balance.can_change_host_club and balance.secretary_license_expires_at is null then null
        when excluded.can_change_host_club and rec.secretary_license_expires_at is null then null
        when balance.can_change_host_club and excluded.can_change_host_club then
          greatest(balance.secretary_license_expires_at, rec.secretary_license_expires_at)
        when excluded.can_change_host_club then rec.secretary_license_expires_at
        else balance.secretary_license_expires_at
      end,
      can_change_host_club = balance.can_change_host_club or excluded.can_change_host_club,
      updated_at = now();

    update public.pending_licenses set claimed_at = now() where id = rec.id;
    v_claimed_count := v_claimed_count + 1;
  end loop;

  return v_claimed_count;
end;
$function$;
