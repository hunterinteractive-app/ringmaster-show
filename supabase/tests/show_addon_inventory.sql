begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(16);

create temp table inventory_fixture (name text primary key, id uuid default gen_random_uuid());
insert into inventory_fixture (name) values
  ('secretary'), ('buyer'), ('other'), ('show'), ('section'), ('ticket'), ('unlimited'),
  ('buyer_ex'), ('second_ex'), ('other_ex'), ('buyer_cart'), ('other_cart'), ('wait_cart');

create function pg_temp.inventory_id(p_name text) returns uuid language sql stable as $$
  select id from inventory_fixture where name = p_name;
$$;
create function pg_temp.inventory_actor(p_name text, p_service boolean default false)
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.inventory_id(p_name)::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.inventory_id(p_name),
    'role', case when p_service then 'service_role' else 'authenticated' end)::text, true);
end;
$$;
create function pg_temp.inventory_item(p_name text default 'ticket', p_admin boolean default false)
returns jsonb language sql as $$
  select item
  from jsonb_array_elements(public.get_show_addons(pg_temp.inventory_id('show'), p_admin)->'items') item
  where item->>'id' = pg_temp.inventory_id(p_name)::text;
$$;
create function pg_temp.inventory_save(p_limit jsonb, p_include boolean default true)
returns uuid language sql as $$
  select public.save_show_addon(pg_temp.inventory_id('show'), jsonb_build_object(
    'id',pg_temp.inventory_id('ticket'),'kind','extra','name','Camping','price_cents',3500,'max_per_exhibitor',6)
    || case when p_include then jsonb_build_object('max_available_quantity',p_limit) else '{}'::jsonb end);
$$;
create function pg_temp.inventory_add(p_cart text, p_ex text, p_quantity int)
returns uuid language sql as $$
  select public.save_cart_addon(pg_temp.inventory_id(p_cart), pg_temp.inventory_id('ticket'),
    pg_temp.inventory_id(p_ex), p_quantity, '{}');
$$;

insert into auth.users (id, aud, role, email)
select id, 'authenticated','authenticated',name||'-'||id||'@example.invalid'
from inventory_fixture where name in ('secretary','buyer','other');

insert into public.shows (id, created_by, owner_user_id, name, start_date, end_date, is_published,
  is_test, entry_close_at, payment_timing_mode, online_payment_fee_mode)
values (pg_temp.inventory_id('show'),pg_temp.inventory_id('secretary'),pg_temp.inventory_id('secretary'),
  'Add-on inventory fixture',current_date,current_date+1,true,true,now()+interval '1 day','online_or_at_show','club_absorbs');
insert into public.show_sections (id, show_id, kind, letter, display_name, sort_order)
values (pg_temp.inventory_id('section'),pg_temp.inventory_id('show'),'open','A','Open A',1);
insert into public.show_fee_settings (show_id, currency) values (pg_temp.inventory_id('show'),'USD');
insert into public.show_section_fee_settings (section_id, fee_per_entry, fee_per_show, fur_fee)
values (pg_temp.inventory_id('section'),10,0,3) on conflict (section_id) do nothing;

insert into public.exhibitors (id, display_name, owner_user_id, exhibitor_number, email, is_active, is_test)
select pg_temp.inventory_id(entry), entry, pg_temp.inventory_id(owner), number, entry||'@example.invalid', true, true
from (values ('buyer_ex','buyer',996731),('second_ex','buyer',996732),('other_ex','other',996733)) v(entry,owner,number);
insert into public.entry_carts (id, user_id, show_id)
select pg_temp.inventory_id(cart),pg_temp.inventory_id(buyer),pg_temp.inventory_id('show')
from (values ('buyer_cart','buyer'),('other_cart','other'),('wait_cart','buyer')) v(cart,buyer);
insert into public.show_payment_settings (show_id, stripe_enabled, square_enabled, paypal_enabled, default_online_provider)
values (pg_temp.inventory_id('show'),true,false,false,'stripe');
insert into public.show_payment_account_links (show_id,provider,status,account_status,charges_enabled,stripe_account_id,provider_account_id)
values (pg_temp.inventory_id('show'),'stripe','active','ready',true,'acct_inventory_fixture','acct_inventory_fixture');

select pg_temp.inventory_actor('secretary');
select public.set_show_addons_enabled(pg_temp.inventory_id('show'),'extra',true);
select pg_temp.inventory_save('4');
select public.save_show_addon(pg_temp.inventory_id('show'),jsonb_build_object('id',pg_temp.inventory_id('unlimited'),
  'kind','extra','name','Unlimited','price_cents',0));
select is(pg_temp.inventory_item('ticket',true)->>'remaining_quantity','4','secretary can see total available stock');
select is(pg_temp.inventory_item('unlimited',true)->>'remaining_quantity',null::text,'uncapped items have no stock count');

select pg_temp.inventory_actor('buyer');
select lives_ok($$select pg_temp.inventory_add('buyer_cart','buyer_ex',3)$$,'buyer can add stock to a draft');
select throws_like($$select pg_temp.inventory_add('buyer_cart','second_ex',2)$$,'%Only 1 remaining for Camping.%','all exhibitors in a cart share the stock');
select lives_ok($$select pg_temp.inventory_add('buyer_cart','buyer_ex',3)$$,'editing a selection replaces its quantity');
select pg_temp.inventory_actor('other');
select lives_ok($$select pg_temp.inventory_add('other_cart','other_ex',4)$$,'another household can draft against available stock');
select is(pg_temp.inventory_item()->>'remaining_quantity','4','plain drafts do not reserve stock');
select pg_temp.inventory_actor('buyer');
select lives_ok($$select public.commit_entry_cart_day_of(pg_temp.inventory_id('buyer_cart'))$$,'pay-at-show order takes its stock');
select is(pg_temp.inventory_item()->>'remaining_quantity','1','catalog counts submitted quantities');
select pg_temp.inventory_actor('other');
select throws_like($$select public.commit_entry_cart_day_of(pg_temp.inventory_id('other_cart'))$$,'%Only 1 remaining for Camping.%','existing draft cannot oversell when submitted');
select pg_temp.inventory_add('other_cart','other_ex',1);
select pg_temp.inventory_actor('other',true);
create temp table checkout_hold as
select (public.create_payment_quote_attempt(pg_temp.inventory_id('other_cart'),pg_temp.inventory_id('other'),
  'stripe',0.02,0.029,30)->>'payment_session_id')::uuid as id;
select is(pg_temp.inventory_item()->>'remaining_quantity','0','an active payment attempt holds the remaining unit');
select pg_temp.inventory_actor('buyer');
select throws_like($$select pg_temp.inventory_add('wait_cart','second_ex',1)$$,'%Camping is sold out.%','sold-out stock cannot be added');
select pg_temp.inventory_actor('other',true);
select public.mark_payment_attempt_terminal((select id from checkout_hold),'stripe','cancelled','fixture','Fixture cancellation',null);
select is(pg_temp.inventory_item()->>'remaining_quantity','1','cancelled checkout releases inventory');

select pg_temp.inventory_actor('secretary');
select throws_like($$select pg_temp.inventory_save('2')$$,'%Enter at least 3.%','staff cannot set the cap below existing orders');
select pg_temp.inventory_save(null,false);
select is(pg_temp.inventory_item('ticket',true)->>'max_available_quantity','4','older editors preserve an omitted stock setting');
select pg_temp.inventory_save('null');
select is(pg_temp.inventory_item('ticket',true)->>'max_available_quantity',null::text,'explicit blank removes the cap');
select * from finish();
rollback;
