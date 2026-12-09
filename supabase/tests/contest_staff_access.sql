begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();

create temporary table contest_staff_fixture(key text primary key, id uuid default gen_random_uuid());
insert into contest_staff_fixture(key) values
  ('owner'), ('existing'), ('restricted'), ('chair'), ('buyer'),
  ('show'), ('other_show'), ('draft_show'), ('section'), ('exhibitor'), ('cart'), ('contest'), ('extra'), ('registration');
grant select on contest_staff_fixture to authenticated;
create function pg_temp.fixture(p_key text) returns uuid language sql
as $$ select id from contest_staff_fixture where key = p_key $$;

create function pg_temp.actor(p_key text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.fixture(p_key)::text, true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', pg_temp.fixture(p_key), 'role', 'authenticated')::text, true);
end;
$$;

insert into auth.users(id, aud, role, email, raw_app_meta_data, raw_user_meta_data)
select id, 'authenticated', 'authenticated', key || '-' || id || '@example.invalid', '{}', '{}'
from contest_staff_fixture where key in ('owner', 'existing', 'restricted', 'chair', 'buyer');
insert into shows(id, created_by, owner_user_id, name, start_date, end_date, is_published, is_test, entry_close_at, payment_timing_mode)
values
  (pg_temp.fixture('show'), pg_temp.fixture('owner'), pg_temp.fixture('owner'),
   'Contest permissions fixture', current_date, current_date+2, true, true, now()+interval '1 day', 'online_or_at_show'),
  (pg_temp.fixture('other_show'), pg_temp.fixture('owner'), pg_temp.fixture('owner'),
   'Other show', current_date, current_date+2, true, true, now()+interval '1 day', 'online_or_at_show'),
  (pg_temp.fixture('draft_show'), pg_temp.fixture('owner'), pg_temp.fixture('owner'),
   'Unpublished contest show', current_date, current_date+2, false, true, now()+interval '1 day', 'online_or_at_show');
insert into show_sections(id, show_id, kind, letter, display_name, sort_order)
values (pg_temp.fixture('section'), pg_temp.fixture('show'), 'open', 'A', 'Open A', 1);
insert into show_fee_settings(show_id, currency) values (pg_temp.fixture('show'), 'USD');
insert into exhibitors(id, display_name, owner_user_id, exhibitor_number, email, is_active, is_test)
values (pg_temp.fixture('exhibitor'), 'Exhibitor', pg_temp.fixture('buyer'), 996727, 'exhibitor@example.invalid', true, true);
insert into entry_carts(id, user_id, show_id)
values (pg_temp.fixture('cart'), pg_temp.fixture('buyer'), pg_temp.fixture('show'));

select pg_temp.actor('owner');
set local role authenticated;
select lives_ok($$ select assign_show_staff_person(pg_temp.fixture('show'), pg_temp.fixture('existing'), 'admin', null) $$,
  'legacy secretary assignment still works');
select lives_ok($$ select assign_show_staff_person(pg_temp.fixture('show'), pg_temp.fixture('restricted'), 'admin', null, false) $$,
  'owner can assign a secretary without contests');
select lives_ok($$ select assign_show_staff_person(pg_temp.fixture('show'), pg_temp.fixture('chair'), 'contests_chair', null) $$,
  'owner can assign a chair');
select assign_show_staff_person(pg_temp.fixture('draft_show'), pg_temp.fixture('chair'), 'contests_chair', null);
select set_show_addons_enabled(pg_temp.fixture('show'), 'contest', true);
select set_show_addons_enabled(pg_temp.fixture('show'), 'extra', true);
select save_show_addon(pg_temp.fixture('show'),
  jsonb_build_object('id', pg_temp.fixture('contest'), 'kind', 'contest', 'name', 'Showmanship',
                     'price_cents', 0, 'contest_config', '{"allow_walkup":true}'::jsonb));
select save_show_addon(pg_temp.fixture('show'),
  jsonb_build_object('id', pg_temp.fixture('extra'), 'kind', 'extra', 'name', 'Ticket', 'price_cents', 0));

select pg_temp.actor('buyer');
select is(jsonb_array_length(get_show_addons(pg_temp.fixture('show'))->'items'), 2, 'exhibitor catalog still shows both offerings');
select save_contest_registration(pg_temp.fixture('cart'), pg_temp.fixture('contest'), pg_temp.fixture('exhibitor'), 1,
  '{}', p_selection_id => pg_temp.fixture('registration'));
select save_cart_addon(pg_temp.fixture('cart'), pg_temp.fixture('extra'), pg_temp.fixture('exhibitor'), 1, '{}');
select commit_free_addon_cart(pg_temp.fixture('cart'));

select pg_temp.actor('existing');
select ok(user_can_manage_show_contests(pg_temp.fixture('show')), 'existing secretary keeps contest access');
select is(jsonb_array_length(get_show_addons(pg_temp.fixture('show'), true)->'items'), 2, 'existing secretary retains both catalog types');
select is(jsonb_array_length(get_show_addon_registrations(pg_temp.fixture('show'))), 2, 'existing secretary retains both report types');

select pg_temp.actor('restricted');
select ok(user_can_manage_show_settings(pg_temp.fixture('show'), auth.uid()), 'restricted secretary keeps show settings');
select ok(not user_can_manage_show_contests(pg_temp.fixture('show')), 'restricted secretary has no contest management');
select is(get_show_addons(pg_temp.fixture('show'), true)->'items'->0->>'kind', 'extra', 'restricted catalog returns add-ons only');
select is(jsonb_array_length(get_show_addon_registrations(pg_temp.fixture('show'))), 1, 'restricted report returns only the add-on order');
select is(get_show_addon_registrations(pg_temp.fixture('show'))->0->>'kind', 'extra', 'contest registration remains private');
select lives_ok($$ select set_show_addons_enabled(pg_temp.fixture('show'), 'extra', false) $$, 'restricted secretary still manages add-ons');
select throws_ok($$ select set_show_addons_enabled(pg_temp.fixture('show'), 'contest', false) $$,
  '42501', 'Contest management permission is required.', 'restricted secretary cannot disable contests');
select throws_ok($$ select update_contest_registration(pg_temp.fixture('registration'), '{"checked_in":true}') $$,
  '42501', 'Contest management permission is required.', 'restricted secretary cannot run contest check-in');
select throws_ok($$ select assign_show_staff_person(pg_temp.fixture('show'), pg_temp.fixture('restricted'), 'contests_chair', null) $$,
  '42501', 'Contest access is required to change this staff role.', 'restricted secretary cannot grant themselves a chair role');
select throws_ok($$ select assign_show_staff_person(pg_temp.fixture('show'), pg_temp.fixture('restricted'), 'admin', null, true) $$,
  '42501', 'Contest access is required to change this staff role.', 'restricted secretary cannot restore their own contest access');
select lives_ok($$ select assign_show_staff_person(pg_temp.fixture('show'), pg_temp.fixture('existing'), 'superintendent', null) $$,
  'restricted secretary still assigns other show staff');

select pg_temp.actor('chair');
select ok(user_can_manage_show_contests(pg_temp.fixture('show')), 'chair manages contests for their assigned show');
select ok(not user_can_manage_show_contests(pg_temp.fixture('other_show')), 'chair access is show-scoped');
select ok(not user_can_manage_show_settings(pg_temp.fixture('show'), auth.uid()), 'chair has no ordinary show settings access');
select ok(not is_show_staff(pg_temp.fixture('show'), auth.uid()), 'chair does not inherit ordinary staff row policies');
select is((select name from shows where id = pg_temp.fixture('draft_show')),
  'Unpublished contest show', 'chair can open their assigned show before it is published');
select lives_ok($$ select save_show_addon(pg_temp.fixture('show'),
  jsonb_build_object('id', pg_temp.fixture('contest'), 'kind', 'contest', 'name', 'Showmanship',
                     'price_cents', 0, 'contest_config', '{"allow_walkup":true}'::jsonb)) $$, 'chair can edit contest setup');
select is(get_show_addons(pg_temp.fixture('show'), true)->'items'->0->>'kind', 'contest', 'chair catalog returns contests only');
select is(jsonb_array_length(get_show_addon_registrations(pg_temp.fixture('show'))), 1, 'chair report returns only the contest registration');
select is(get_show_addon_registrations(pg_temp.fixture('show'))->0->>'kind', 'contest', 'add-on order remains private');
select throws_ok($$ select set_show_addons_enabled(pg_temp.fixture('show'), 'extra', true) $$,
  '42501', 'Only show secretaries and administrators can manage contests and add-ons.', 'chair cannot manage add-ons');
select throws_ok($$ select get_show_addon_registrations(pg_temp.fixture('other_show')) $$,
  '42501', 'Show staff permission is required.', 'chair cannot read registrations for another show');
select throws_ok($$ select register_contest_walkup(pg_temp.fixture('contest'), pg_temp.fixture('exhibitor'), pg_temp.fixture('cart'), '{}') $$,
  '42501', 'Invalid registration request.', 'chair cannot reuse an exhibitor cart for a walk-up');
select lives_ok($$ select update_contest_registration(pg_temp.fixture('registration'),
  '{"checked_in":true,"result":{"status":"recorded","place":1,"awards":[]}}') $$, 'chair can check in and place a contest entry');
select lives_ok($$ select publish_contest_results(pg_temp.fixture('contest'), true) $$, 'chair can publish results');

select pg_temp.actor('buyer');
select is(get_contest_results(pg_temp.fixture('show'))->0#>>'{result,place}', '1', 'exhibitor sees published contest results');

select pg_temp.actor('owner');
select lives_ok($$ select remove_show_staff_role(
  (select id from role_assignments where show_id = pg_temp.fixture('show') and user_id = pg_temp.fixture('chair') and role = 'contests_chair')) $$,
  'owner can remove the chair assignment');
select pg_temp.actor('chair');
select ok(not user_can_manage_show_contests(pg_temp.fixture('show')), 'removed chair loses contest access');

reset role;
select * from finish();
rollback;
