begin;
set local search_path = public, extensions;
select plan(14);

create temporary table test_ids (key text primary key, id uuid default gen_random_uuid());
insert into test_ids(key) values ('owner'), ('entrant'), ('show'), ('section'), ('exhibitor'), ('entry');
create function pg_temp.id(text) returns uuid language sql
as $$ select id from test_ids where key = $1 $$;
grant select on test_ids to authenticated;

insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data)
select id, 'authenticated', 'authenticated', id || '@example.invalid', '{}', '{}'
from test_ids where key in ('owner', 'entrant');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('owner'), 'role', 'authenticated')::text, true);
insert into shows (id, created_by, name, start_date, end_date, timezone, entry_close_at)
values (pg_temp.id('show'), pg_temp.id('owner'), 'Change deadline fixture',
  current_date + 10, current_date + 10, 'America/New_York', now() - interval '1 hour');
insert into exhibitors (id, display_name, email, owner_user_id)
values (pg_temp.id('exhibitor'), 'Deadline exhibitor', 'deadline@example.invalid', pg_temp.id('entrant'));
insert into show_sections (id, show_id, kind, letter, is_enabled, sort_order)
values (pg_temp.id('section'), pg_temp.id('show'), 'open', 'A', true, 1);
insert into entries (id, show_id, section_id, exhibitor_id, exhibitor_user_id,
  is_fur, status, species, tattoo, breed, variety, class_name, sex)
values (pg_temp.id('entry'), pg_temp.id('show'), pg_temp.id('section'), pg_temp.id('exhibitor'),
  pg_temp.id('entrant'), false, 'entered', 'rabbit', 'OLD1', 'Havana', 'Black', 'Senior', 'Buck');

select is((select entry_change_cutoffs(s) from shows s where id = pg_temp.id('show')),
  null::jsonb, 'existing shows have no custom cutoffs');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('entrant'), 'role', 'authenticated')::text, true);
set local role authenticated;
select throws_ok(format('select apply_entry_section_changes(%L, array[%L::uuid], %L)',
  pg_temp.id('entry'), pg_temp.id('section'), '{"tattoo":"TOOLATE"}'),
  'P0001', 'Entry deadline passed. Editing and restoring are locked.', 'legacy entry close still applies');
reset role;

update shows set entry_change_breed_through = current_date - 2,
  entry_change_sex_through = date '2027-03-14',
  entry_change_tattoo_through = current_date + 2
where id = pg_temp.id('show');
select is((select (entry_change_cutoffs(s)->>'sex')::timestamptz from shows s where id = pg_temp.id('show')),
  '2027-03-15 04:00:00+00'::timestamptz, 'date includes the whole calendar day across daylight saving');
update shows set entry_change_sex_time = time '20:15' where id = pg_temp.id('show');
select is((select (entry_change_cutoffs(s)->>'sex')::timestamptz from shows s where id = pg_temp.id('show')),
  '2027-03-15 00:15:00+00'::timestamptz, 'explicit cutoff uses the show time on the selected date');
select ok((select (entry_change_cutoffs(s)->>'class_name')::timestamptz = entry_close_at
  from shows s where id = pg_temp.id('show')), 'unset class uses entry close');
update shows set entry_change_sex_through = current_date + 2 where id = pg_temp.id('show');
set local role authenticated;
select lives_ok(format('select apply_entry_section_changes(%L, array[%L::uuid], %L)',
  pg_temp.id('entry'), pg_temp.id('section'), '{"tattoo":"NEW1","sex":"Doe"}'),
  'open sex and ear number changes work after entry close');
select throws_ok(format('select apply_entry_section_changes(%L, array[%L::uuid], %L)',
  pg_temp.id('entry'), pg_temp.id('section'), '{"tattoo":"WRONG","class_name":"Junior"}'),
  'P0001', 'The class change deadline has passed.', 'an expired class blocks a mixed edit atomically');
select throws_ok(format('update entries set breed=%L where id=%L','Dutch',pg_temp.id('entry')),
  'P0001', 'The breed change deadline has passed.', 'direct updates also respect field deadlines');
select throws_ok(format('select apply_entry_section_changes(%L, array[%L::uuid], %L, false)',
  pg_temp.id('entry'), pg_temp.id('section'), '{}'),
  'P0001', 'Entry deadline passed. Editing and restoring are locked.', 'later edits do not extend restoration');
reset role;
select is((select tattoo from entries where id = pg_temp.id('entry')), 'NEW1',
  'a failed mixed edit did not overwrite the earlier tattoo');

with deadlines as (
  select (now() at time zone 'America/New_York') - interval '3 hours' as past,
         (now() at time zone 'America/New_York') + interval '3 hours' as upcoming
)
update shows set entry_change_sex_through = past::date, entry_change_sex_time = past::time,
  entry_change_tattoo_through = upcoming::date, entry_change_tattoo_time = upcoming::time
from deadlines where id = pg_temp.id('show');
set local role authenticated;
select throws_ok(format('select apply_entry_section_changes(%L, array[%L::uuid], %L)',
  pg_temp.id('entry'), pg_temp.id('section'), '{"sex":"Buck"}'),
  'P0001', 'The sex change deadline has passed.', 'the timed cutoff locks sex changes');
select lives_ok(format('select apply_entry_section_changes(%L, array[%L::uuid], %L)',
  pg_temp.id('entry'), pg_temp.id('section'), '{"tattoo":"STILLOPEN"}'),
  'a later ear-number cutoff still permits edits');
reset role;

select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('owner'), 'role', 'authenticated')::text, true);
insert into role_assignments (show_id, user_id, role) values (pg_temp.id('show'), pg_temp.id('owner'), 'admin')
on conflict do nothing;
set local role authenticated;
select lives_ok(format('select apply_entry_section_changes(%L, array[%L::uuid], %L)',
  pg_temp.id('entry'), pg_temp.id('section'), '{"class_name":"Junior"}'),
  'show staff can still make corrections');
reset role;
update shows set is_locked = true where id = pg_temp.id('show');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id('entrant'), 'role', 'authenticated')::text, true);
set local role authenticated;
select throws_ok(format('select apply_entry_section_changes(%L, array[%L::uuid], %L)',
  pg_temp.id('entry'), pg_temp.id('section'), '{"tattoo":"LOCKED"}'),
  'P0001', 'Show is locked. Changes are not allowed.', 'the show lock takes precedence over an open field');
reset role;
select * from finish();
rollback;
