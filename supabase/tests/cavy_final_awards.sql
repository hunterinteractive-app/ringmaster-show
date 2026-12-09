begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(13);

create temp table cavy_finals_fixture (name text primary key, id uuid default gen_random_uuid());
insert into cavy_finals_fixture (name) values
  ('owner'), ('show'), ('section'), ('rabbit'), ('cavy'), ('reserve'),
  ('class_judge'), ('cavy_judge'), ('workspace');

create function pg_temp.cavy_id(p_name text) returns uuid language sql stable as $$
  select id from cavy_finals_fixture where name = p_name;
$$;

insert into auth.users (id) values (pg_temp.cavy_id('owner'));
insert into public.shows (id, name, owner_user_id, created_by, start_date, end_date, final_award_mode)
values (pg_temp.cavy_id('show'), 'Cavy finals fixture', pg_temp.cavy_id('owner'),
  pg_temp.cavy_id('owner'), current_date, current_date, 'four_six_bis');
insert into public.show_sections (id, show_id, kind, letter, is_enabled)
values (pg_temp.cavy_id('section'), pg_temp.cavy_id('show'), 'open', 'A', true);
insert into public.role_assignments (user_id, show_id, role)
values (pg_temp.cavy_id('owner'), pg_temp.cavy_id('show'), 'superintendent');

insert into public.judges (id, name)
select id, name from cavy_finals_fixture where name in ('class_judge', 'cavy_judge');
insert into public.judge_assignments (show_id, judge_id, assignment_label)
select pg_temp.cavy_id('show'), id, name from cavy_finals_fixture
where name in ('class_judge', 'cavy_judge');

insert into public.entries (id, show_id, section_id, species, breed, variety, sex, class_name,
  status, is_shown, placement, result_status, judged_by_show_judge_id)
values
  (pg_temp.cavy_id('rabbit'), pg_temp.cavy_id('show'), pg_temp.cavy_id('section'),
   'rabbit', 'Mini Rex', 'Black', 'Buck', 'Senior', 'entered', true, '1', 'Shown', pg_temp.cavy_id('class_judge')),
  (pg_temp.cavy_id('cavy'), pg_temp.cavy_id('show'), pg_temp.cavy_id('section'),
   'cavy', 'American', 'Black', 'Boar', 'Senior', 'entered', true, '1', 'Shown', pg_temp.cavy_id('class_judge')),
  (pg_temp.cavy_id('reserve'), pg_temp.cavy_id('show'), pg_temp.cavy_id('section'),
   'cavy', 'Teddy', 'Black', 'Sow', 'Senior', 'entered', true, '1', 'Shown', pg_temp.cavy_id('class_judge'));
insert into public.entry_awards (show_id, entry_id, award_code, award_judge_id)
select pg_temp.cavy_id('show'), pg_temp.cavy_id(entry), award, pg_temp.cavy_id('class_judge')
from (values ('rabbit','BOB'), ('rabbit','B4C'), ('rabbit','BIS'),
  ('cavy','BOB'), ('reserve','BOB')) awards(entry, award);

select set_config('request.jwt.claims', '{"role":"service_role"}', true);
create function pg_temp.cavy_readiness() returns jsonb language sql stable as $$
  select public.get_judging_section_readiness(pg_temp.cavy_id('show'), pg_temp.cavy_id('section'));
$$;

select is((select use_cavy_final_awards from public.shows where id = pg_temp.cavy_id('show')),
  true, 'new shows use the cavy rule by default');
select ok(pg_temp.cavy_readiness()->'missing_final_awards' @> '[{"species":"cavy","award_code":"BIS"}]',
  'a mixed section requires a cavy BIS even when the rabbit BIS is recorded');
select ok(pg_temp.cavy_readiness()->'suggested_final_awards' @> '[{"species":"cavy","award_code":"RIS"}]',
  'a second cavy breed winner makes Reserve available as an optional award');

insert into public.entry_awards (show_id, entry_id, award_code, award_judge_id)
values (pg_temp.cavy_id('show'), pg_temp.cavy_id('cavy'), 'BIS', pg_temp.cavy_id('class_judge'));
select is((pg_temp.cavy_readiness()->>'ready')::boolean, true,
  'cavy BIS from Best of Breed completes the mixed section without cavy Reserve or Best 4/6');

insert into public.entry_awards (show_id, entry_id, award_code)
values (pg_temp.cavy_id('show'), pg_temp.cavy_id('reserve'), 'RIS');
select is((pg_temp.cavy_readiness()->>'missing_final_award_judge_count')::int, 1,
  'a recorded cavy Reserve still needs its award judge');

insert into public.superintendent_workspaces (id, name, show_ids)
values (pg_temp.cavy_id('workspace'), 'Cavy finals', array[pg_temp.cavy_id('show')]);
insert into public.show_judging_assignments (show_id, judge_id, table_number, sort_order, is_judge_change, breed_id)
values (pg_temp.cavy_id('show'), pg_temp.cavy_id('class_judge'), '1', 0, true, '__judge_change__'),
  (pg_temp.cavy_id('show'), pg_temp.cavy_id('cavy_judge'), '2', 0, true, '__judge_change__');
insert into public.workspace_specialties (workspace_id, name, breed, entry_count, table_number, sort_order, award_section_id, award_code)
values (pg_temp.cavy_id('workspace'), 'Rabbit BIS', 'BIS', 0, '1', 1, pg_temp.cavy_id('section'), 'BIS');
select is(private.result_lineup_award_judge(pg_temp.cavy_id('show'),pg_temp.cavy_id('section'),'cavy','BIS'),
  null::uuid, 'the rabbit BIS judge does not fill the cavy judge');
select set_config('request.jwt.claims', jsonb_build_object(
  'role','authenticated','sub',pg_temp.cavy_id('owner'))::text, true);
select lives_ok($$select public.mutate_workspace_lineup(pg_temp.cavy_id('workspace'),
  public.workspace_lineup_versions(pg_temp.cavy_id('workspace')), 'award_add',
  jsonb_build_object('p_section_id',pg_temp.cavy_id('section'),'p_award_code','CAVY_FINALS',
    'p_table_number','2','p_sort_order',1))$$, 'cavy finals can be planned in Rabbit Best 4/6 mode');
select set_config('request.jwt.claims', '{"role":"service_role"}', true);
select is((pg_temp.cavy_readiness()->>'ready')::boolean, true,
  'a separate cavy finals judge satisfies the optional Reserve when it is awarded');
select is(private.result_lineup_award_judge(pg_temp.cavy_id('show'),pg_temp.cavy_id('section'),'rabbit','BIS'),
  pg_temp.cavy_id('class_judge'), 'rabbit BIS keeps its own plan');

delete from public.entry_awards where entry_id = pg_temp.cavy_id('reserve') and award_code = 'RIS';
update public.shows set final_award_mode = 'bis_1ris_2ris' where id = pg_temp.cavy_id('show');
select ok(pg_temp.cavy_readiness()->'missing_final_awards' @> '[{"species":"rabbit","award_code":"1RIS"}]',
  'the all-breed rabbit section still requires first Reserve in ranked mode');
select ok(not (pg_temp.cavy_readiness()->'missing_final_awards' @> '[{"species":"cavy"}]'),
  'changing the rabbit format does not change cavy requirements');

update public.shows set final_award_mode = 'bis_ris', is_locked = true
where id = pg_temp.cavy_id('show');
select ok(not (pg_temp.cavy_readiness()->'missing_final_awards' @> '[{"species":"cavy"}]'),
  'a show locked after using the new rule keeps the rule for historical reads');
update public.shows set use_cavy_final_awards = null where id = pg_temp.cavy_id('show');
select ok(pg_temp.cavy_readiness()->'missing_final_awards' @> '[{"species":"cavy","award_code":"RIS"}]',
  'previously locked shows retain their original award format');

select * from finish();
rollback;
