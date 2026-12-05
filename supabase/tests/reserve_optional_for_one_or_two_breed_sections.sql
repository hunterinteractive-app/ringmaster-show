begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(13);

create temp table reserve_fixture (key text primary key, id uuid default gen_random_uuid());
insert into reserve_fixture (key) values
  ('owner'), ('show'), ('judge'), ('one'), ('two'), ('three'), ('open');

create function pg_temp.fixture_id(p_key text) returns uuid language sql stable as $$
  select id from reserve_fixture where key = p_key;
$$;

insert into auth.users(id) values (pg_temp.fixture_id('owner'));
insert into public.shows(id, name, owner_user_id, created_by, start_date, end_date, final_award_mode)
values (pg_temp.fixture_id('show'), 'Reserve fixture', pg_temp.fixture_id('owner'),
  pg_temp.fixture_id('owner'), current_date, current_date, 'bis_ris');

create temp table reserve_breeds as
select distinct on (name) name, id from public.breeds
where local_show_id is null and is_active and species::text = 'rabbit'
  and name in ('Satin', 'Mini Rex', 'Netherland Dwarf')
order by name, id;

insert into public.show_sections (id, show_id, kind, letter, is_enabled, breed_scope, allowed_breed_ids)
values (pg_temp.fixture_id('one'), pg_temp.fixture_id('show'), 'open', 'A', true, 'single',
    array(select id from reserve_breeds where name = 'Satin')),
  (pg_temp.fixture_id('two'), pg_temp.fixture_id('show'), 'open', 'B', true, 'limited',
    array(select id from reserve_breeds where name in ('Satin', 'Mini Rex'))),
  (pg_temp.fixture_id('three'), pg_temp.fixture_id('show'), 'open', 'C', true, 'limited',
    array(select id from reserve_breeds)),
  (pg_temp.fixture_id('open'), pg_temp.fixture_id('show'), 'open', 'D', true, 'all', null);

insert into public.judges(id, name) values (pg_temp.fixture_id('judge'), 'Fixture Judge');
insert into public.judge_assignments(show_id, judge_id, assignment_label)
values (pg_temp.fixture_id('show'), pg_temp.fixture_id('judge'), 'Judge');

insert into public.entries(id, show_id, section_id, species, breed, variety, sex, class_name,
  status, is_shown, placement, result_status, judged_by_show_judge_id)
select gen_random_uuid(), pg_temp.fixture_id('show'), pg_temp.fixture_id(section.key),
  'rabbit', breed.name, 'Black', 'Buck', 'Senior', 'entered', true, '1', 'Shown', pg_temp.fixture_id('judge')
from (values ('one'), ('two'), ('three'), ('open')) section(key)
cross join (values ('Satin'), ('Mini Rex')) breed(name)
where section.key <> 'one' or breed.name = 'Satin';

insert into public.entry_awards(show_id, entry_id, award_code, award_judge_id)
select e.show_id, e.id, award.code, pg_temp.fixture_id('judge')
from public.entries e cross join (values ('BOB'), ('BIS')) award(code)
where e.show_id = pg_temp.fixture_id('show') and (award.code = 'BOB' or e.breed = 'Satin');

select set_config('request.jwt.claims', '{"role":"service_role"}', true);
create function pg_temp.readiness(p_section text) returns jsonb language sql stable as $$
  select public.get_judging_section_readiness(pg_temp.fixture_id('show'), pg_temp.fixture_id(p_section));
$$;

select is((pg_temp.readiness('two')->>'ready')::boolean, true,
  'two eligible breeds with two Best of Breed winners can finish with BIS');
select is(pg_temp.readiness('two')->'suggested_final_awards'->0->>'award_code', 'RIS',
  'Reserve remains available as an optional award');
select is((pg_temp.readiness('three')->>'ready')::boolean, false,
  'three eligible breeds still require Reserve even when only two entered');
select is((pg_temp.readiness('open')->>'ready')::boolean, false,
  'an all-breed section still requires Reserve when only two breeds entered');
select is(
  public.show_results_readiness_scoped(pg_temp.fixture_id('show'),
    array[pg_temp.fixture_id('two'), pg_temp.fixture_id('three')])->'missing_final_awards'->0->>'section_id',
  pg_temp.fixture_id('three')::text,
  'combined closeout identifies the larger section as missing Reserve');

insert into public.entry_awards (show_id, entry_id, award_code)
select e.show_id, e.id, 'RIS' from public.entries e
where e.section_id = pg_temp.fixture_id('two') and e.breed = 'Mini Rex';
select is((pg_temp.readiness('two')->>'missing_final_award_judge_count')::integer, 1,
  'an optional Reserve still requires a judge when awarded');
delete from public.entry_awards where show_id = pg_temp.fixture_id('show') and award_code = 'RIS';

update public.shows set final_award_mode = 'bis_1ris_2ris' where id = pg_temp.fixture_id('show');
select is((pg_temp.readiness('one')->>'ready')::boolean, true,
  'one eligible breed can finish with BIS in ranked Reserve mode');
select is((pg_temp.readiness('two')->>'ready')::boolean, true,
  'two eligible breeds can finish with BIS in ranked Reserve mode');
select is(pg_temp.readiness('three')->'missing_final_awards'->0->>'award_code', '1RIS',
  'ranked first Reserve remains required for three eligible breeds');
delete from public.entry_awards ea using public.entries e
where e.id = ea.entry_id and e.section_id = pg_temp.fixture_id('one') and ea.award_code = 'BIS';
select is(pg_temp.readiness('one')->'missing_final_awards'->0->>'award_code', 'BIS',
  'Best in Show is still required for a single-breed section');

insert into public.show_breeds (show_id, breed_id, is_enabled)
select pg_temp.fixture_id('show'), b.id, b.name <> 'Netherland Dwarf' from reserve_breeds b;
update public.shows set final_award_mode = 'bis_ris' where id = pg_temp.fixture_id('show');
select is((pg_temp.readiness('open')->>'ready')::boolean, true,
  'two breeds enabled for the show qualify an all-breed section');
select is((pg_temp.readiness('three')->>'ready')::boolean, true,
  'effective eligibility uses the intersection of show and section breed settings');

update public.show_breeds set is_enabled = false where show_id = pg_temp.fixture_id('show');
select is((pg_temp.readiness('open')->>'ready')::boolean, false,
  'zero configured eligible breeds do not qualify for optional Reserve');

select * from finish();
rollback;
