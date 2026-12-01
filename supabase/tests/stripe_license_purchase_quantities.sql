begin;
set local timezone = 'UTC';

create function pg_temp.assert_license_quantity(ok boolean, description text)
returns void language plpgsql as $$
begin
  if ok is not true then raise exception '%', description; end if;
end;
$$;

insert into auth.users(id, email, email_confirmed_at)
values ('1dec0000-0000-4000-8000-000000000001', 'quantity@example.invalid', now()),
       ('1dec0000-0000-4000-8000-000000000002', 'annual-quantity@example.invalid', now()),
       ('1dec0000-0000-4000-8000-000000000003', 'pending-quantity@example.invalid', now()),
       ('1dec0000-0000-4000-8000-000000000004', 'lifetime-quantity@example.invalid', now()),
       ('1dec0000-0000-4000-8000-000000000005', 'expired-quantity@example.invalid', now());

insert into public.account_license_balances(user_id, purchased_show_days, consumed_show_days,
  unlimited_access, unlimited_active, unlimited_expires_at)
values ('1dec0000-0000-4000-8000-000000000001', 5, 2, false, false, null),
       ('1dec0000-0000-4000-8000-000000000002', 4, 1, true, true, now() + interval '3 months'),
       ('1dec0000-0000-4000-8000-000000000004', 0, 0, true, true, null),
       ('1dec0000-0000-4000-8000-000000000005', 0, 0, true, false, now() - interval '1 year');

set local role service_role;
select public.fulfill_stripe_license_purchase(
  'cs_quantity_single', 'quantity@example.invalid', null, '1dec0000-0000-4000-8000-000000000001', 'single_show', 3);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_single', 'quantity@example.invalid', null, '1dec0000-0000-4000-8000-000000000001', 'single_show', 3);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_bundle', 'quantity@example.invalid', null, '1dec0000-0000-4000-8000-000000000001', 'four_shows', 2);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_annual', 'annual-quantity@example.invalid', null, '1dec0000-0000-4000-8000-000000000002', 'unlimited', 2);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_lifetime', 'lifetime-quantity@example.invalid', null, '1dec0000-0000-4000-8000-000000000004', 'unlimited', 3);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_expired', 'expired-quantity@example.invalid', null, '1dec0000-0000-4000-8000-000000000005', 'unlimited', 3);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_pending_annual', 'pending-quantity@example.invalid', null, null, 'unlimited', 2);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_pending_renewal', 'pending-quantity@example.invalid', null, null, 'unlimited', 1);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_pending_tokens', 'pending-quantity@example.invalid', null, null, 'single_show', 3);
select public.fulfill_stripe_license_purchase(
  'cs_quantity_pending_tokens', 'pending-quantity@example.invalid', null, '1dec0000-0000-4000-8000-000000000003', 'single_show', 3);
reset role;

select pg_temp.assert_license_quantity(
  (select purchased_show_days = 16 and consumed_show_days = 2 from public.account_license_balances
   where user_id = '1dec0000-0000-4000-8000-000000000001'),
  'Three singles and two four-packs add 11 tokens despite duplicate delivery');
select pg_temp.assert_license_quantity(
  (select unlimited_expires_at = now() + interval '3 months' + interval '2 years'
   and purchased_show_days = 4 and consumed_show_days = 1 from public.account_license_balances
   where user_id = '1dec0000-0000-4000-8000-000000000002'),
  'Two prepaid years extend the active term');
select pg_temp.assert_license_quantity(
  (select unlimited_expires_at is null from public.account_license_balances
   where user_id = '1dec0000-0000-4000-8000-000000000004'),
  'Lifetime unlimited access stays lifetime');
select pg_temp.assert_license_quantity(
  (select unlimited_active and unlimited_expires_at = now() + interval '3 years'
   from public.account_license_balances where user_id = '1dec0000-0000-4000-8000-000000000005'),
  'Expired access restarts with the purchased years');
select pg_temp.assert_license_quantity(
  not exists (select 1 from public.account_license_balances where user_id = '1dec0000-0000-4000-8000-000000000003'),
  'A retry cannot credit a pending purchase a second time after the account appears');

set local role authenticated;
select set_config('request.jwt.claim.sub','1dec0000-0000-4000-8000-000000000003', true);
select pg_temp.assert_license_quantity(
  public.claim_pending_licenses('1dec0000-0000-4000-8000-000000000003', 'pending-quantity@example.invalid') = 3,
  'The verified account claims three pending purchases');
select pg_temp.assert_license_quantity(
  public.claim_pending_licenses('1dec0000-0000-4000-8000-000000000003', 'pending-quantity@example.invalid') = 0,
  'Pending purchases can only be claimed once');
reset role;

select pg_temp.assert_license_quantity(
  (select purchased_show_days = 3 and unlimited_expires_at = now() + interval '3 years'
   from public.account_license_balances where user_id = '1dec0000-0000-4000-8000-000000000003'),
  'Pending annual purchases stack on claim alongside token purchases');
select pg_temp.assert_license_quantity(
  not has_function_privilege('authenticated',
    'public.fulfill_stripe_license_purchase(text,text,text,uuid,text,integer)', 'EXECUTE'),
  'The fulfillment RPC is service-only');

select 'Stripe license quantity checks passed';
rollback;
