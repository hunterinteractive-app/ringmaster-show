begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(10);

create temp table award_judge_fixture (key text primary key, id uuid default gen_random_uuid());
insert into award_judge_fixture (key) values
  ('owner'), ('outsider'), ('show'), ('section'), ('other_section'),
  ('winner'), ('reserve'), ('class_judge'), ('finals_judge'), ('unassigned_judge'), ('workspace');
grant select on award_judge_fixture to authenticated;
insert into auth.users(id) select id from award_judge_fixture where key in ('owner', 'outsider');

create function pg_temp.fixture_id(p_key text) returns uuid language sql stable as $$
  select id from award_judge_fixture where key = p_key;
$$;

insert into public.shows(id, name, owner_user_id, created_by, start_date, end_date, final_award_mode)
values (pg_temp.fixture_id('show'), 'Award judge fixture', pg_temp.fixture_id('owner'),
  pg_temp.fixture_id('owner'), current_date, current_date, 'bis_ris');
insert into public.show_sections(id, show_id, kind, letter, is_enabled)
values (pg_temp.fixture_id('section'), pg_temp.fixture_id('show'), 'open', 'A', true),
  (pg_temp.fixture_id('other_section'), pg_temp.fixture_id('show'), 'open', 'B', true);
insert into public.judges(id, name)
select id, key from award_judge_fixture where key in ('class_judge','finals_judge','unassigned_judge');
insert into public.judge_assignments(show_id, judge_id, assignment_label)
select pg_temp.fixture_id('show'),id,key from award_judge_fixture where key in ('class_judge','finals_judge');
insert into public.entries(id, show_id, section_id, species, breed, variety, sex, class_name,
  status, is_shown, placement, result_status, judged_by_show_judge_id)
values (pg_temp.fixture_id('winner'), pg_temp.fixture_id('show'), pg_temp.fixture_id('section'),
  'rabbit','Mini Rex','Black','Buck','Senior','entered',true,'1','Shown',pg_temp.fixture_id('class_judge')),
  (pg_temp.fixture_id('reserve'), pg_temp.fixture_id('show'), pg_temp.fixture_id('section'),
  'rabbit','Havana','Black','Doe','Senior','entered',true,'1','Shown',pg_temp.fixture_id('class_judge'));
insert into public.entry_awards(show_id, entry_id, award_code) values
  (pg_temp.fixture_id('show'), pg_temp.fixture_id('winner'),'BOB'),
  (pg_temp.fixture_id('show'), pg_temp.fixture_id('winner'),'BIS'),
  (pg_temp.fixture_id('show'), pg_temp.fixture_id('reserve'),'BOB'),
  (pg_temp.fixture_id('show'), pg_temp.fixture_id('reserve'),'RIS');

create function pg_temp.readiness(p_section text default 'section') returns jsonb language sql as $$
  select public.show_results_readiness_scoped(pg_temp.fixture_id('show'), array[pg_temp.fixture_id(p_section)]);
$$;
create function pg_temp.save_winner(p_judge text) returns void language sql as $$
  select from public.save_results_entry_with_award_judges(
    pg_temp.fixture_id('show'), pg_temp.fixture_id('winner'), '1','Shown',null,true,false,
    pg_temp.fixture_id('class_judge'),'Staff',null,array['BOB','BIS'],false,
    jsonb_build_object('BIS',pg_temp.fixture_id(p_judge))
  );
$$;

select is((pg_temp.readiness()->>'missing_final_award_judge_count')::int, 2,
  'saved awards without judges block their section');
select is((pg_temp.readiness()->>'ready')::boolean, false,
  'finalization readiness rejects unassigned finals judges');
select is((pg_temp.readiness('other_section')->>'missing_final_award_judge_count')::int, 0,
  'another section is unaffected');

insert into public.superintendent_workspaces(id,name,show_ids)
values (pg_temp.fixture_id('workspace'),'Award judge fixture',array[pg_temp.fixture_id('show')]);
insert into public.show_judging_assignments(show_id, judge_id, table_number, sort_order, is_judge_change, breed_id)
values (pg_temp.fixture_id('show'),pg_temp.fixture_id('finals_judge'),'1',0,true,'__judge_change__');
insert into public.workspace_specialties(workspace_id, name, breed, entry_count, table_number, sort_order, award_section_id, award_code)
values (pg_temp.fixture_id('workspace'),'BIS / RIS','BIS / RIS',0,'1',1,pg_temp.fixture_id('section'),'FINALS');

select is(public.get_results_award_judges(pg_temp.fixture_id('show'),pg_temp.fixture_id('winner'),false)->>'BIS',
  pg_temp.fixture_id('finals_judge')::text, 'the superintendent selection prefills the award');
select is((pg_temp.readiness()->>'missing_final_award_judge_count')::int, 0,
  'a valid lineup judge satisfies the requirement for older saved awards');
select is((pg_temp.readiness()->>'ready')::boolean, true,
  'finalization readiness accepts assigned finals judges');

select set_config('request.jwt.claims',jsonb_build_object('role','authenticated','sub',pg_temp.fixture_id('outsider'))::text,true);
set local role authenticated;
select throws_ok($$select pg_temp.save_winner('class_judge')$$,'42501',
  'You do not have permission to enter results for this show.', 'other show staff cannot set the award judge');
reset role;

select set_config('request.jwt.claims','{"role":"service_role"}',true);
select throws_ok($$select pg_temp.save_winner('unassigned_judge')$$,'23514',
  'Select an assigned show judge for BIS.', 'the server rejects judges who are not on the show roster');
select lives_ok($$select pg_temp.save_winner('class_judge')$$,'the winner and confirmed judge save together');
select is(public.get_results_award_judges(pg_temp.fixture_id('show'),pg_temp.fixture_id('winner'),false)->>'BIS',
  pg_temp.fixture_id('class_judge')::text, 'the confirmed choice overrides the lineup');

select * from finish();
rollback;
