begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(30);

create temp table renewal_fixture (name text primary key, id uuid default gen_random_uuid());
insert into renewal_fixture (name) values
  ('secretary'), ('buyer'), ('other'), ('show'), ('section'), ('offering'), ('duplicate_offering'),
  ('adult'), ('spouse'), ('youth'), ('older_youth'), ('outsider'), ('cart'), ('renewal'), ('another_renewal');

create function pg_temp.renewal_id(p_name text) returns uuid language sql stable as $$
  select id from renewal_fixture where name = p_name;
$$;

create function pg_temp.renewal_actor(p_name text, p_service boolean default false) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.renewal_id(p_name)::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.renewal_id(p_name),
    'role', case when p_service then 'service_role' else 'authenticated' end)::text, true);
end;
$$;

create function pg_temp.save_renewal(p_plan text, p_years int, p_people text[], p_quantity int default 1,
  p_selection text default 'renewal', p_membership_number text default ' ISR-0007 ')
returns uuid language sql as $$
  select public.save_contest_registration(
    pg_temp.renewal_id('cart'), pg_temp.renewal_id('offering'), pg_temp.renewal_id('adult'), p_quantity, '{}',
    p_registration_data := jsonb_build_object(
      'plan', p_plan, 'years', p_years, 'total_cents', 1, 'confirmed', true,
      'mailing_address', '1 Test St, Indianapolis IN 46201', 'phone', '3175550134', 'email', 'buyer@example.invalid',
      'members', (select jsonb_agg(jsonb_build_object(
        'exhibitor_id', pg_temp.renewal_id(name), 'youth', name in ('youth','older_youth')
      ) || case when name = 'youth' then jsonb_build_object('isrba_membership_number', p_membership_number)
        else '{}'::jsonb end) from unnest(p_people) name)
    ),
    p_selection_id := pg_temp.renewal_id(p_selection)
  );
$$;

create function pg_temp.renewal_row() returns jsonb language sql as $$
  select item from jsonb_array_elements(public.get_cart_addons(pg_temp.renewal_id('cart'))) item
  where item->>'id' = pg_temp.renewal_id('renewal')::text;
$$;

insert into auth.users (id, aud, role, email)
select id, 'authenticated','authenticated',name||'-'||id||'@example.invalid'
from renewal_fixture where name in ('secretary','buyer','other');

insert into public.shows (id, created_by, owner_user_id, name, start_date, end_date, is_published,
  is_test, entry_close_at, payment_timing_mode, online_payment_fee_mode)
values (pg_temp.renewal_id('show'),pg_temp.renewal_id('secretary'),pg_temp.renewal_id('secretary'),
  'ISRBA renewal fixture', make_date(extract(year from current_date)::integer + 1, 2, 20),
  make_date(extract(year from current_date)::integer + 1, 2, 21),true,true,
  now()+interval '1 day','online_or_at_show','club_absorbs');
insert into public.show_sections (id, show_id, kind, letter, display_name, sort_order)
values (pg_temp.renewal_id('section'),pg_temp.renewal_id('show'),'open','A','Open A',1);
insert into public.show_fee_settings (show_id, currency) values (pg_temp.renewal_id('show'),'USD');
insert into public.show_payment_settings (show_id, stripe_enabled, square_enabled, paypal_enabled, default_online_provider)
values (pg_temp.renewal_id('show'),true,false,false,'stripe');
insert into public.show_payment_account_links (show_id,provider,status,account_status,charges_enabled,stripe_account_id,provider_account_id)
values (pg_temp.renewal_id('show'),'stripe','active','ready',true,'acct_renewal_fixture','acct_renewal_fixture');

insert into public.exhibitors (id, display_name, owner_user_id, exhibitor_number, email, is_active, is_test, birth_date, arba_number)
select pg_temp.renewal_id(name), name, pg_temp.renewal_id(owner), number, name||'@example.invalid', true, true, birthday, arba
from (values
  ('adult','buyer',996801,null::date,71001),
  ('spouse','buyer',996802,null::date,71002),
  ('youth','buyer',996803,(current_date-interval '12 years')::date,71003),
  ('older_youth','buyer',996804,(current_date-interval '20 years')::date,71004),
  ('outsider','other',996805,null::date,71005)
) v(name,owner,number,birthday,arba);
insert into public.entry_carts (id, user_id, show_id)
values (pg_temp.renewal_id('cart'),pg_temp.renewal_id('buyer'),pg_temp.renewal_id('show'));

select pg_temp.renewal_actor('secretary');
select public.set_show_addons_enabled(pg_temp.renewal_id('show'),'extra',true);
select lives_ok($$select public.save_show_addon(pg_temp.renewal_id('show'), jsonb_build_object(
  'id', pg_temp.renewal_id('offering'), 'name', 'ISRBA Membership Renewal', 'kind', 'extra',
  'price_cents', 900, 'isrba_membership', true
))$$, 'secretary can configure the membership add-on');
select throws_like($$select public.save_show_addon(pg_temp.renewal_id('show'), jsonb_build_object(
  'id', pg_temp.renewal_id('duplicate_offering'), 'name', 'Another renewal', 'kind', 'extra',
  'price_cents', 800, 'isrba_membership', true
))$$, '%one_isrba_renewal_per_show%', 'one renewal offering per show');
select pg_temp.renewal_actor('buyer');
select is((public.get_show_addons(pg_temp.renewal_id('show'))->'items'->0->>'membership_year')::int,
  extract(year from current_date)::int + 1, 'advance sales use the show year');
select throws_like($$select public.save_cart_addon(pg_temp.renewal_id('cart'), pg_temp.renewal_id('offering'),
  pg_temp.renewal_id('adult'), 1, '{}')$$, '%Choose a membership type%', 'ordinary add-on checkout cannot bypass the membership form');
select lives_ok($$select pg_temp.save_renewal('adult',1,array['adult'])$$, 'single adult renews without an animal');
select is(pg_temp.renewal_row()->>'unit_price_cents','1100','server prices the renewal without trusting a client-supplied amount');
select is(pg_temp.renewal_row()#>>'{registration_data,members,0,isrba_membership_number}',null::text,'ISRBA membership number is optional');
select lives_ok($$select pg_temp.save_renewal('couple',2,array['adult','spouse'])$$, 'couple renewal accepts two named adults');
select is(pg_temp.renewal_row()->>'unit_price_cents','3100','a multi-year couple renewal includes the dollar once');
select lives_ok($$select pg_temp.save_renewal('youth',1,array['youth'])$$, 'youth ARBA number and birth date come from the household profile');
select is(pg_temp.renewal_row()->>'unit_price_cents','900','one-year youth renewal costs nine dollars');
select is(pg_temp.renewal_row()#>>'{registration_data,members,0,isrba_membership_number}','ISR-0007','member snapshot stores the trimmed number as text');
select throws_like($$select pg_temp.save_renewal('youth',1,array['youth'],p_membership_number := repeat('X',65))$$,
  '%Enter an ISRBA membership number up to 64 characters%', 'the server limits the length of membership numbers');
select throws_like($$select pg_temp.save_renewal('youth',1,array['older_youth'])$$, '%through age 18%', 'youth age is validated');
select lives_ok($$select pg_temp.save_renewal('lifetime',1,array['adult'])$$, 'lifetime renewal saves');
select is(pg_temp.renewal_row()->>'unit_price_cents','15100','lifetime has a one-time rate');
select is(pg_temp.renewal_row()#>>'{registration_data,expires_on}',null::text,'lifetime has no expiration');
select throws_like($$select pg_temp.save_renewal('adult',1,array['outsider'])$$, '%active exhibitor from this household%', 'cannot renew for another household profile');
select throws_like($$select pg_temp.save_renewal('couple',1,array['adult','adult'])$$, '%only once%', 'duplicate rosters are rejected');
select throws_like($$select pg_temp.save_renewal('adult',1,array['adult'],2)$$, '%separately%', 'quantity cannot replace member lists');
select lives_ok($$select pg_temp.save_renewal('family',6,array['adult','spouse','youth'])$$, 'family renews for two adults and named youth');
select is(pg_temp.renewal_row()->>'unit_price_cents','12100','family adds the youth rate for each year and the dollar once for the entire renewal');
select throws_like($$select pg_temp.save_renewal('adult',1,array['adult'],1,'another_renewal')$$,
  '%already has a renewal%', 'a separate purchase cannot duplicate a covered member');
savepoint current_membership_season;
update public.shows set start_date = (now() at time zone 'America/Indiana/Indianapolis')::date
where id = pg_temp.renewal_id('show');
select pg_temp.save_renewal('family',2,array['adult','spouse','youth']);
select is(pg_temp.renewal_row()->>'unit_price_cents','4100','current-season renewals use the same total');
rollback to current_membership_season;
select is(jsonb_array_length(public.get_show_addon_registrations(null,pg_temp.renewal_id('buyer'))),0,'an abandoned cart does not appear as an order');
savepoint at_show_checkout;
select lives_ok($$select public.commit_entry_cart_day_of(pg_temp.renewal_id('cart'))$$, 'a cart with only a priced renewal can submit through normal checkout');
rollback to at_show_checkout;
select pg_temp.renewal_actor('buyer',true);
create temp table renewal_quote as
select public.create_payment_quote_attempt(pg_temp.renewal_id('cart'),pg_temp.renewal_id('buyer'),'stripe',0.02,0.029,30) q;
select is((select q->'quote'->>'show_balance_total_cents' from renewal_quote),'12100','online quote includes the updated membership price');
select lives_ok($$select public.finalize_entry_cart_paid(pg_temp.renewal_id('cart'), (q->>'payment_session_id')::uuid,
  'stripe','pi_renewal_fixture',(q->'quote'->>'expected_amount_cents')::int,q->'quote'->>'currency') from renewal_quote$$,
  'the regular payment callback settles the renewal');
select pg_temp.renewal_actor('secretary');
select is(public.get_show_addon_registrations(pg_temp.renewal_id('show'))->0->>'payment_status','paid','secretary sees the settled renewal');
select is((select member->>'isrba_membership_number'
  from jsonb_array_elements(public.get_show_addon_registrations(pg_temp.renewal_id('show'))#>'{0,registration_data,members}') member
  where member->>'name' = 'youth'),'ISR-0007','secretary can export the paid member’s club number');

select * from finish();
rollback;
