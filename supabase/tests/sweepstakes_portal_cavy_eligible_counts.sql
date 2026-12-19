begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(8);

create temporary table portal_fixture (name text primary key, id uuid default gen_random_uuid());
insert into portal_fixture (name) values
  ('chair'), ('club'), ('show'), ('exhibitor'), ('open_a'), ('open_b'), ('youth_a');

create function pg_temp.fixture_id(text) returns uuid language sql as $$
  select id from portal_fixture where name = $1;
$$;

insert into auth.users (id) values (pg_temp.fixture_id('chair'));
insert into public.shows (id, name, owner_user_id, start_date, end_date) values
  (pg_temp.fixture_id('show'), 'Portal Count Fixture', pg_temp.fixture_id('chair'), current_date, current_date);
insert into public.exhibitors (id, display_name, email) values
  (pg_temp.fixture_id('exhibitor'), 'Portal Count Exhibitor', 'portal-count-exhibitor@example.test');
insert into public.show_sections (id, show_id, kind, letter, judging_date, is_enabled) values
  (pg_temp.fixture_id('open_a'), pg_temp.fixture_id('show'), 'open', 'A', current_date, true),
  (pg_temp.fixture_id('open_b'), pg_temp.fixture_id('show'), 'open', 'B', current_date, true),
  (pg_temp.fixture_id('youth_a'), pg_temp.fixture_id('show'), 'youth', 'A', current_date, true);

insert into public.entries (
  show_id, section_id, exhibitor_id, species, breed, variety, sex, class_name, tattoo, status, scratched_at
)
select pg_temp.fixture_id('show'), pg_temp.fixture_id(section), pg_temp.fixture_id('exhibitor'),
  species, breed, 'Black', case when species = 'cavy' then 'Boar' else 'Buck' end, 'Senior', tattoo, status, scratched_at
from (values
  ('open_a', 'cavy', 'American', 'CA1', 'entered', null::timestamptz),
  ('open_a', 'cavy', 'Teddy', 'CA2', 'entered', null),
  ('open_a', 'cavy', 'American', 'CA3', 'scratched', null),
  ('open_a', 'cavy', 'Teddy', 'CA4', 'entered', now()),
  ('open_a', 'rabbit', 'Dutch', 'RA1', 'entered', null),
  ('open_b', 'cavy', 'American', 'CB1', 'entered', null),
  ('youth_a', 'rabbit', 'Dutch', 'RY1', 'entered', null)
) as fixture(section, species, breed, tattoo, status, scratched_at);

insert into public.sweepstakes_portal_clubs (id, name) values
  (pg_temp.fixture_id('club'), 'Portal Eligible Count Test Club');
insert into public.sweepstakes_portal_assignments (portal_club_id, recipient_email) values
  (pg_temp.fixture_id('club'), 'portal-count-chair@example.test');
insert into public.show_sanctions (
  show_id, section_id, breed_name, club_name, sanction_number, sanctioning_body
)
select pg_temp.fixture_id('show'), pg_temp.fixture_id(section), breed,
  'Portal Eligible Count Test Club', sanction, sanctioning_body
from (values
  ('open_a', 'Cavy', 'PORTAL-COUNT-CAVY-A', 'NATIONAL CLUB'),
  ('open_b', 'Cavy', 'PORTAL-COUNT-CAVY-B', 'NATIONAL CLUB'),
  ('youth_a', 'Cavy', 'PORTAL-COUNT-CAVY-Y', 'NATIONAL CLUB'),
  ('open_a', 'Dutch', 'PORTAL-COUNT-DUTCH', 'NATIONAL CLUB'),
  ('open_a', 'All Breeds', 'PORTAL-COUNT-STATE', 'STATE CLUB'),
  ('open_a', 'Cavy', 'PORTAL-COUNT-SHARED', 'NATIONAL CLUB'),
  ('open_b', 'Cavy', 'PORTAL-COUNT-SHARED', 'NATIONAL CLUB'),
  ('open_a', 'Dutch', 'PORTAL-COUNT-SHARED', 'NATIONAL CLUB')
) as fixture(section, breed, sanction, sanctioning_body);

insert into public.show_report_artifacts (show_id, report_name, artifact_status, section_ids, metadata) values
  (pg_temp.fixture_id('show'), 'sweepstakes_report', 'generated', array[pg_temp.fixture_id('open_a')],
   '{"breed_name":"Cavy","club_name":"Portal Eligible Count Test Club","sanction_number":"PORTAL-COUNT-SHARED"}'),
  (pg_temp.fixture_id('show'), 'sweepstakes_report', 'queued', array[pg_temp.fixture_id('open_a'), pg_temp.fixture_id('open_b')],
   jsonb_build_object('breed_name', 'Cavy', 'club_name', 'Portal Eligible Count Test Club',
     'sanction_number', 'PORTAL-COUNT-SHARED', 'section_id', pg_temp.fixture_id('open_b')));

do $$
begin
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', pg_temp.fixture_id('chair'), 'role', 'authenticated', 'email', 'portal-count-chair@example.test'
  )::text, true);
end;
$$;
set local role authenticated;

create function pg_temp.eligible_count(text) returns integer language sql as $$
  select (item->>'eligible_entry_count')::integer
  from jsonb_array_elements(public.get_sweepstakes_portal_shows_payload()) as item
  where item->>'sanction_number' = $1;
$$;

select is(pg_temp.eligible_count('PORTAL-COUNT-CAVY-A'), 2,
  'Open A Cavy sanction counts both breeds and excludes scratches and rabbits');
select is(pg_temp.eligible_count('PORTAL-COUNT-CAVY-B'), 1,
  'Open B Cavy sanction counts only its own section');
select is(pg_temp.eligible_count('PORTAL-COUNT-CAVY-Y'), 0,
  'Youth A Cavy sanction shows zero when the section has only rabbits');
select is(pg_temp.eligible_count('PORTAL-COUNT-DUTCH'), 1,
  'Dutch sanction still counts entries by breed');
select is(pg_temp.eligible_count('PORTAL-COUNT-STATE'), 3,
  'State club sanction still counts both species in its section');
select results_eq(
  $$select item->>'section_label', item->>'breed_name', item->>'report_status'
    from jsonb_array_elements(public.get_sweepstakes_portal_shows_payload()) as item
    where item->>'sanction_number' = 'PORTAL-COUNT-SHARED'
    order by 1, 2$$,
  $$values ('Open A'::text, 'Cavy'::text, 'generated'::text),
           ('Open A', 'Dutch', 'not_ready'), ('Open B', 'Cavy', 'queued')$$,
  'Shared sanction numbers keep each breed and section report status separate');

do $$
begin
  perform set_config('request.jwt.claims', '{"role":"authenticated","email":"portal-count-unassigned@example.test"}', true);
end;
$$;
select is(public.get_sweepstakes_portal_shows_payload(), '[]'::jsonb,
  'Unassigned user cannot see any portal rows');
select ok(not has_function_privilege('authenticated', 'public.list_sweepstakes_portal_shows_base()', 'execute'),
  'Base query remains private to the portal wrapper');

select * from finish();
rollback;
