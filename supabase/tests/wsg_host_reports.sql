begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();

create temporary table wsg_fixture(key text primary key, id uuid default gen_random_uuid());
insert into wsg_fixture(key) values ('owner'), ('buyer'), ('show'), ('section'), ('cart'), ('contest'),
  ('exhibitor'), ('tenth'), ('absent'), ('dq'), ('club'), ('sanction');
grant select on wsg_fixture to authenticated, service_role;
create function pg_temp.wsg_id(p_key text) returns uuid language sql
as $$ select id from wsg_fixture where key = p_key $$;
create function pg_temp.wsg_actor(p_key text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.wsg_id(p_key)::text, true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', pg_temp.wsg_id(p_key), 'role', 'authenticated')::text, true);
end;
$$;

insert into storage.buckets(id, name, public) values ('show-files', 'show-files', false)
on conflict do nothing;
insert into storage.objects(bucket_id, name) values
  ('show-files', 'wsg-host-reports/' || pg_temp.wsg_id('show') || '/fixture.pdf'),
  ('show-files', 'wsg-ordinary-fixture/' || pg_temp.wsg_id('show') || '/fixture.pdf');
create policy wsg_fixture_bucket_read on storage.objects for select to authenticated
using (bucket_id = 'show-files');

insert into auth.users(id, aud, role, email)
select id, 'authenticated', 'authenticated', key || '-' || id || '@example.invalid'
from wsg_fixture where key in ('owner', 'buyer');
insert into shows(id, created_by, owner_user_id, name, start_date, end_date,
  is_published, is_test, entry_close_at, payment_timing_mode)
values (pg_temp.wsg_id('show'), pg_temp.wsg_id('owner'), pg_temp.wsg_id('owner'),
  'WSG report fixture', current_date, current_date + 2, true, true, now()+interval '1 day', 'online_or_at_show');
insert into show_fee_settings(show_id, currency) values (pg_temp.wsg_id('show'), 'USD');
insert into show_sections(id, show_id, kind, letter, display_name, sort_order)
values (pg_temp.wsg_id('section'), pg_temp.wsg_id('show'), 'open', 'A', 'Open A', 1);
insert into exhibitors(id, display_name, owner_user_id, exhibitor_number, email, is_active, is_test)
values (pg_temp.wsg_id('exhibitor'), 'Fiber Artist', pg_temp.wsg_id('buyer'),
  996727, 'private@example.invalid', true, true);
insert into entry_carts(id, user_id, show_id)
values (pg_temp.wsg_id('cart'), pg_temp.wsg_id('buyer'), pg_temp.wsg_id('show'));

insert into public.breed_clubs(id, club_name, breed_name, club_type, sanctioning_body)
values (pg_temp.wsg_id('club'), 'WSG routing fixture',
  'WSG fixture ' || pg_temp.wsg_id('club'), 'National Breed Clubs', 'NATIONAL CLUB');
insert into public.breed_club_contacts(breed_club_id, contact_role, email, is_active, is_primary)
values (pg_temp.wsg_id('club'), 'WSG Sweepstakes', 'wsg-only@example.invalid', true, false);

create temporary table wsg_sanction_trigger_fixture (
  breed_club_id uuid, breed_name text, sanctioning_body text, club_name text, sweepstakes_email text
);
create trigger wsg_check_breed_contact before insert on wsg_sanction_trigger_fixture
for each row execute function public.sync_show_sanction_from_master();
insert into wsg_sanction_trigger_fixture (breed_club_id, sanctioning_body)
values (pg_temp.wsg_id('club'), 'NATIONAL CLUB');
select is((select sweepstakes_email from wsg_sanction_trigger_fixture), null::text,
  'sanction defaults exclude the WSG address when it is the only contact');

insert into public.show_sanctions (id, show_id, section_id, breed_name, club_name,
  sanctioning_body, sanction_number, request_status)
values (pg_temp.wsg_id('sanction'), pg_temp.wsg_id('show'), pg_temp.wsg_id('section'),
  'WSG fixture ' || pg_temp.wsg_id('club'), 'WSG routing fixture',
  'NATIONAL CLUB', 'WSG-fixture', 'not_requested');
select public.prepare_club_delivery_targets(pg_temp.wsg_id('show'));
select is((select sweepstakes_email from public.show_sanctions where id = pg_temp.wsg_id('sanction')),
  null::text, 'club report delivery excludes the WSG address');
insert into public.breed_club_contacts(breed_club_id, contact_role, email, is_active, is_primary)
values (pg_temp.wsg_id('club'), 'Breed Sweepstakes', 'breed-only@example.invalid', true, true);
select public.prepare_club_delivery_targets(pg_temp.wsg_id('show'));
select is((select sweepstakes_email from public.show_sanctions where id = pg_temp.wsg_id('sanction')),
  'breed-only@example.invalid', 'club report delivery still uses its breed sweepstakes contact');

create function pg_temp.claim_wsg() returns jsonb language sql
as $$
  select public.claim_wsg_host_delivery(pg_temp.wsg_id('show'), pg_temp.wsg_id('contest'),
    'wsg@example.invalid',
    current_setting('wsg_test.published_at', true)::timestamptz);
$$;

select pg_temp.wsg_actor('owner');
set local role authenticated;
select set_show_addons_enabled(pg_temp.wsg_id('show'), 'contest', true);
select save_show_addon(pg_temp.wsg_id('show'), jsonb_build_object(
  'id', pg_temp.wsg_id('contest'), 'kind', 'contest', 'name', 'Wool, Skein & Garment',
  'price_cents', 0, 'max_per_exhibitor', 5, 'contest_config',
  '{"entry_type":"project","report_format":"narbc_wsg","places":10,"categories":["Wool A1","Skein E"],"awards":[{"name":"Best Wool","recipients":1,"scope":"contest"}]}'::jsonb
));
select is(public.get_wsg_host_reports(pg_temp.wsg_id('show'))->0->>'due_date',
  (current_date + 32)::text, 'default due date is 30 days after the show ends');
select is(public.get_wsg_host_reports(pg_temp.wsg_id('show'))->0->>'recipient_email',
  public.get_wsg_host_reports(pg_temp.wsg_id('show'))->0->>'directory_email',
  'the dedicated club directory address is used without a show override');
select is((select count(*) from storage.objects where bucket_id = 'show-files'
  and name = 'wsg-host-reports/' || pg_temp.wsg_id('show') || '/fixture.pdf'),
  0::bigint, 'a broad bucket policy cannot expose a WSG archive');
select is((select count(*) from storage.objects where bucket_id = 'show-files'
  and name = 'wsg-ordinary-fixture/' || pg_temp.wsg_id('show') || '/fixture.pdf'),
  1::bigint, 'ordinary show reports retain their storage access');
select throws_ok($$select public.update_wsg_host_report(pg_temp.wsg_id('contest'),
  'requested', null, 'wsg@example.invalid', true)$$, 'P0001',
  'Automatic delivery requires an approved sanction and a valid recipient email.',
  'automatic delivery requires a confirmed sanction');
select public.update_wsg_host_report(pg_temp.wsg_id('contest'),
  'sanctioned', current_date + 35, 'wsg@example.invalid', true);
select is(public.get_wsg_host_reports(pg_temp.wsg_id('show'))->0->>'due_date',
  (current_date + 35)::text, 'due date override is saved');
select is(public.get_wsg_host_reports(pg_temp.wsg_id('show'))->0->>'recipient_email',
  'wsg@example.invalid', 'the show recipient override takes priority');

select pg_temp.wsg_actor('buyer');
select throws_ok($$select public.get_wsg_host_reports(pg_temp.wsg_id('show'))$$,
  '42501', 'Contest management permission is required.', 'recipients stay private');
select throws_ok($$select public.get_wsg_host_report(pg_temp.wsg_id('contest'))$$,
  '42501', 'Contest management permission is required.', 'unpublished host data stays private');
select ok(not has_function_privilege('authenticated',
  'public.claim_wsg_host_delivery(uuid,uuid,text,timestamptz)', 'EXECUTE'), 'delivery claim is restricted to the server');
select save_contest_registration(pg_temp.wsg_id('cart'), pg_temp.wsg_id('contest'),
  pg_temp.wsg_id('exhibitor'), 1, '{}', p_selection_id => pg_temp.wsg_id(key),
  p_registration_data => jsonb_build_object('category','Wool A1', 'project_title', key)
    || case when key = 'absent' then '{}'::jsonb
       else jsonb_build_object('wsg_display_allowed', key = 'tenth') end)
from wsg_fixture where key in ('tenth','absent','dq');
select commit_free_addon_cart(pg_temp.wsg_id('cart'));

select pg_temp.wsg_actor('owner');
select update_contest_registration(pg_temp.wsg_id('tenth'),
  '{"result":{"status":"recorded","place":10,"awards":["Best Wool"]}}');
select update_contest_registration(pg_temp.wsg_id('absent'), '{"result":{"status":"absent"}}');
select update_contest_registration(pg_temp.wsg_id('dq'), '{"result":{"status":"disqualified"}}');
select is((select count(*) from jsonb_array_elements(
  public.get_show_addon_registrations(pg_temp.wsg_id('show'))) entry
  where entry->'registration_data'->'wsg_display_allowed' = 'true'::jsonb),
  1::bigint, 'display permission persists only for the opted-in item');
select is((select count(*) from jsonb_array_elements(
  public.get_show_addon_registrations(pg_temp.wsg_id('show'))) entry
  where entry->'registration_data'->'wsg_display_allowed' is null),
  1::bigint, 'a legacy entry can keep its unrecorded consent');
select is(jsonb_array_length(public.get_wsg_host_report(pg_temp.wsg_id('contest'))->'entries'),
  2, 'class count includes DQ and excludes absent items');
select is((select entry->>'place' from jsonb_array_elements(
  public.get_wsg_host_report(pg_temp.wsg_id('contest'))->'entries') entry where entry->>'status' = 'recorded'),
  '10', 'host snapshot contains tenth place');
select ok(position('private@example.invalid' in
  public.get_wsg_host_report(pg_temp.wsg_id('contest'))::text) = 0,
  'host snapshot omits contact details');

reset role;
set local role service_role;
select is(pg_temp.claim_wsg(),
  null::jsonb, 'unpublished results are not emailed');
reset role;
set local role authenticated;
select publish_contest_results(pg_temp.wsg_id('contest'), true);
select set_config('wsg_test.published_at',
  public.get_wsg_host_report(pg_temp.wsg_id('contest'))->>'published_at', true);
reset role;
set local role service_role;
select throws_ok($$select public.claim_wsg_host_delivery(pg_temp.wsg_id('show'),
  pg_temp.wsg_id('contest'), 'different@example.invalid',
  current_setting('wsg_test.published_at')::timestamptz)$$, 'P0001',
  'The WSG recipient or published results changed. Review the send again.',
  'a changed recipient requires fresh confirmation');
create temporary table wsg_claim as
select pg_temp.claim_wsg() as value;
select is((select value->>'recipient' from wsg_claim), 'wsg@example.invalid',
  'delivery destination comes from confirmed settings');
select throws_ok($$select pg_temp.claim_wsg()$$,
  'P0001', 'A WSG delivery is already in progress.', 'simultaneous requests cannot double-send');
select public.finish_wsg_host_delivery(pg_temp.wsg_id('contest'), (select (value->>'id')::uuid from wsg_claim),
  pg_temp.wsg_id('owner'), null, false);
select is(pg_temp.claim_wsg(),
  (select value from wsg_claim), 'ambiguous retries reuse the same attachment data and delivery key');
select throws_ok($$select public.finish_wsg_host_delivery(pg_temp.wsg_id('contest'),
  (select (value->>'id')::uuid from wsg_claim), pg_temp.wsg_id('owner'),
  'mock-confirmed-email', false, 'unrelated-report.pdf')$$, 'P0001',
  'The WSG delivery claim or archive is unavailable.', 'cannot record a PDF from another path');
select public.finish_wsg_host_delivery(pg_temp.wsg_id('contest'), (select (value->>'id')::uuid from wsg_claim),
  pg_temp.wsg_id('owner'), 'mock-confirmed-email', false,
  'wsg-host-reports/' || pg_temp.wsg_id('show') || '/' || pg_temp.wsg_id('contest') || '/fixture.pdf');
select is(pg_temp.claim_wsg(),
  null::jsonb, 'a successful report is skipped on subsequent sends');

reset role;
set local role authenticated;
select ok(public.get_wsg_host_reports(pg_temp.wsg_id('show'))->0->>'sent_at' is not null,
  'staff can track the date the provider accepted the message');
select is(public.get_wsg_host_reports(pg_temp.wsg_id('show'))->0->>'sent_copy_available',
  'true', 'staff can see that the exact sent PDF is available');
select is(public.get_wsg_host_report(pg_temp.wsg_id('contest'))->>'sent_archive_path',
  'wsg-host-reports/' || pg_temp.wsg_id('show') || '/' || pg_temp.wsg_id('contest') || '/fixture.pdf',
  'staff can retrieve the stored sent report through the authorized endpoint');

select is(jsonb_array_length(public.get_wsg_item_returns(pg_temp.wsg_id('contest'))),
  2, 'returns include disqualified and exclude absent items');
select throws_ok($$select public.sign_wsg_item_return(pg_temp.wsg_id('contest'),
  pg_temp.wsg_id('exhibitor'), array[pg_temp.wsg_id('tenth')], 'Fiber Artist')$$,
  'P0001', 'The items awaiting return changed. Reload the list before signing.',
  'the signer must see all outstanding items for that exhibitor');
select throws_ok($$select public.sign_wsg_item_return(pg_temp.wsg_id('contest'),
  pg_temp.wsg_id('exhibitor'), array[pg_temp.wsg_id('tenth'), pg_temp.wsg_id('dq')], '  ')$$,
  'P0001', 'Enter the exhibitor’s typed signature.', 'sign-off needs a typed name');
select lives_ok($$select public.sign_wsg_item_return(pg_temp.wsg_id('contest'),
  pg_temp.wsg_id('exhibitor'), array[pg_temp.wsg_id('tenth'), pg_temp.wsg_id('dq')], 'Fiber Artist')$$,
  'staff can record an exhibitor’s signature against published results');
select lives_ok($$select public.sign_wsg_item_return(pg_temp.wsg_id('contest'),
  pg_temp.wsg_id('exhibitor'), array[pg_temp.wsg_id('dq'), pg_temp.wsg_id('tenth')], 'Fiber Artist')$$,
  'an identical retry can safely return success');
select is((select count(*) from jsonb_array_elements(
  public.get_wsg_item_returns(pg_temp.wsg_id('contest'))) item
  where item->>'typed_signature' = 'Fiber Artist' and item->>'signed_at' is not null),
  2::bigint, 'both items return the persisted signature and date without duplicates');
select pg_temp.wsg_actor('buyer');
select throws_ok($$select public.get_wsg_item_returns(pg_temp.wsg_id('contest'))$$,
  '42501', 'Contest management permission is required.', 'receipt details are private');
select throws_ok($$select public.sign_wsg_item_return(pg_temp.wsg_id('contest'),
  pg_temp.wsg_id('exhibitor'), array[pg_temp.wsg_id('tenth'), pg_temp.wsg_id('dq')], 'Fiber Artist')$$,
  '42501', 'Contest management permission is required.', 'an exhibitor cannot sign through staff RPCs');
reset role;
select is((select recorded_by from show_addons_private.wsg_item_return_receipts
  where offering_id = pg_temp.wsg_id('contest')), pg_temp.wsg_id('owner'),
  'the receipt ties the signature to the staff account');
select * from finish();
rollback;
