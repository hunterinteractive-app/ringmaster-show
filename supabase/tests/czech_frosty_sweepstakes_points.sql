begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(6);

create temporary table czech_fixture (name text primary key, id uuid default gen_random_uuid());
insert into czech_fixture (name) values ('owner'), ('show'), ('buck_exhibitor'), ('doe_exhibitor'), ('open_a'), ('open_b');
create function pg_temp.fixture_id(text) returns uuid language sql as $$
  select id from czech_fixture where name = $1;
$$;

insert into auth.users (id) values (pg_temp.fixture_id('owner'));
insert into public.shows (id, name, owner_user_id, start_date, end_date) values
  (pg_temp.fixture_id('show'), 'Czech Frosty Points Fixture', pg_temp.fixture_id('owner'), date '2026-08-22', date '2026-08-22');
insert into public.exhibitors (id, display_name, email) values
  (pg_temp.fixture_id('buck_exhibitor'), 'Buck Exhibitor', 'czech-buck@example.test'),
  (pg_temp.fixture_id('doe_exhibitor'), 'Doe Exhibitor', 'czech-doe@example.test');
insert into public.breeds (name, species)
select 'Czech Frosty', 'rabbit'
where not exists (select 1 from public.breeds where name = 'Czech Frosty' and species::text = 'rabbit');
insert into public.show_sections (id, show_id, kind, letter, judging_date, is_enabled) values
  (pg_temp.fixture_id('open_a'), pg_temp.fixture_id('show'), 'open', 'A', date '2026-08-22', true),
  (pg_temp.fixture_id('open_b'), pg_temp.fixture_id('show'), 'open', 'B', date '2026-08-22', true);

insert into public.entries (show_id, section_id, exhibitor_id, species, breed, variety, sex, class_name, tattoo, placement, is_shown)
select pg_temp.fixture_id('show'), pg_temp.fixture_id('open_a'), pg_temp.fixture_id('buck_exhibitor'),
  'rabbit', 'Czech Frosty', 'Standard', 'Buck', 'Senior', 'B' || place, place::text, true
from generate_series(1, 8) as place;
insert into public.entries (
  show_id, section_id, exhibitor_id, species, breed, variety, sex, class_name, tattoo, placement,
  is_shown, is_fur, scratched_at
)
select pg_temp.fixture_id('show'), pg_temp.fixture_id(section), pg_temp.fixture_id('doe_exhibitor'),
  'rabbit', breed, variety, 'Doe', 'Senior', tattoo, placement, shown, fur, scratched_at
from (values
  ('open_a', 'Czech Frosty', 'Standard', 'D1', '1', true, false, null::timestamptz),
  ('open_a', 'Czech Frosty', 'Standard', 'ABSENT', null, false, false, null),
  ('open_a', 'Czech Frosty', 'Standard', 'SCRATCHED', null, true, false, now()),
  ('open_a', 'Czech Frosty', 'Standard', 'FUR', null, true, true, null),
  ('open_a', 'Dutch', 'Black', 'OTHER-BREED', '1', true, false, null),
  ('open_b', 'Czech Frosty', 'Standard', 'B-SHOW', '1', true, false, null)
) as entry(section, breed, variety, tattoo, placement, shown, fur, scratched_at);

insert into public.entry_awards (show_id, entry_id, award_code)
select e.show_id, e.id, award.code
from public.entries e
join (values ('B1', 'BOB'), ('D1', 'BOSB'), ('B-SHOW', 'BOB')) as award(tattoo, code) using (tattoo)
where e.show_id = pg_temp.fixture_id('show');

select count(*) from public.calculate_sweepstakes_for_breed(pg_temp.fixture_id('show'), 'Czech Frosty', 'OPEN', 'A');
select is((select points from public.sweepstakes_entry_results
  where show_id = pg_temp.fixture_id('show') and tattoo = 'B1' and points_source = 'BOB'),
  18::numeric, 'BOB uses twice the nine judged Czech Frosties');
select is((select points from public.sweepstakes_entry_results
  where show_id = pg_temp.fixture_id('show') and tattoo = 'D1' and points_source = 'BOSB'),
  9::numeric, 'BOSB uses the full breed count across both sexes');
select is((select points from public.sweepstakes_entry_results
  where show_id = pg_temp.fixture_id('show') and tattoo = 'B1' and points_source = 'CLASS'),
  48::numeric, 'the first-place class score still uses the eight class entries');
select is((select total_points from public.sweepstakes_results
  where show_id = pg_temp.fixture_id('show') and show_letter = 'A' and exhibitor_id::text = pg_temp.fixture_id('doe_exhibitor')::text),
  15::numeric, 'the exhibitor total includes the corrected breed award and class points');

select count(*) from public.calculate_sweepstakes_for_breed(pg_temp.fixture_id('show'), 'Czech Frosty', 'OPEN', 'B');
select is((select points from public.sweepstakes_entry_results
  where show_id = pg_temp.fixture_id('show') and tattoo = 'B-SHOW' and points_source = 'BOB'),
  2::numeric, 'the second show section uses only its own judged breed count');
select count(*) from public.calculate_sweepstakes_for_breed(pg_temp.fixture_id('show'), 'Czech Frosty', 'OPEN', 'A');
select is((select sum(points) from public.sweepstakes_entry_results
  where show_id = pg_temp.fixture_id('show') and show_letter = 'A' and points_source in ('BOB', 'BOSB')),
  27::numeric, 'refreshing a report recalculates rather than stacking breed points');

select * from finish();
rollback;
