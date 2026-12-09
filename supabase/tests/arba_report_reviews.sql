begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select no_plan();

create temporary table review_fixture (name text primary key, id uuid default gen_random_uuid());
insert into review_fixture(name) values ('owner'), ('secretary'), ('unrelated'),
  ('show'), ('run'), ('section'), ('arba'), ('exhibitor'), ('queued');
grant select on review_fixture to authenticated;
create function pg_temp.review_id(p_name text) returns uuid language sql
as $$ select id from review_fixture where name = p_name $$;

create function pg_temp.review_actor(p_name text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.review_id(p_name)::text, true);
  perform set_config('request.jwt.claims',
    jsonb_build_object('sub', pg_temp.review_id(p_name), 'role', 'authenticated')::text, true);
end;
$$;

insert into auth.users (id, aud, role, email)
select id, 'authenticated', 'authenticated', name || '-' || id || '@example.invalid'
from review_fixture where name in ('owner', 'secretary', 'unrelated');

insert into shows (id, name, created_by, owner_user_id, start_date, end_date)
values (pg_temp.review_id('show'), 'ARBA review fixture',
  pg_temp.review_id('owner'), pg_temp.review_id('owner'), current_date, current_date);
insert into role_assignments (show_id, user_id, role)
values (pg_temp.review_id('show'), pg_temp.review_id('secretary'), 'admin');
-- The local closeout fixture schema also models the legacy finalize grant.
do $$
begin
  if to_regclass('public.show_managers') is not null then
    insert into public.show_managers(show_id, user_id, can_finalize)
    values (pg_temp.review_id('show'), pg_temp.review_id('owner'), true),
      (pg_temp.review_id('show'), pg_temp.review_id('secretary'), true)
    on conflict (show_id, user_id) do update set can_finalize = true;
  end if;
end;
$$;
insert into show_sections (id, show_id, kind, letter)
values (pg_temp.review_id('section'), pg_temp.review_id('show'), 'open', 'A');

insert into show_finalize_runs (id, show_id, run_status, scope_key, scope_label, section_ids)
values (pg_temp.review_id('run'), pg_temp.review_id('show'), 'completed', 'review-fixture',
  'Open A', array[pg_temp.review_id('section')]);

set local session_replication_role = replica;
insert into show_report_artifacts (
  id, show_id, finalize_run_id, report_name, artifact_status, is_current,
  scope_key, section_ids, artifact_key, generation, storage_bucket, storage_path, generated_at
)
select id, pg_temp.review_id('show'), pg_temp.review_id('run'),
  (case when name = 'exhibitor' then 'exhibitor_report' else 'arba_report' end)::report_type,
  (case when name = 'queued' then 'queued' else 'generated' end)::artifact_status, true,
  'review-fixture', array[pg_temp.review_id('section')], name, 1,
  'reports', name || '.pdf', now()
from review_fixture where name in ('arba', 'exhibitor', 'queued');
set local session_replication_role = origin;

select pg_temp.review_actor('owner');
set local role authenticated;
select lives_ok($$insert into arba_report_reviews(artifact_id,generation)
  values (pg_temp.review_id('arba'),1) on conflict do nothing$$, 'owner records the current ARBA PDF');
select is((select reviewed_by from arba_report_reviews where artifact_id=pg_temp.review_id('arba')),
  auth.uid(), 'reviewer is set by the database');
select ok((select reviewed_at is not null from arba_report_reviews where artifact_id=pg_temp.review_id('arba')),
  'record contains a server timestamp');
select lives_ok($$insert into arba_report_reviews(artifact_id,generation)
  values (pg_temp.review_id('arba'),1) on conflict do nothing$$, 'opening a report again is idempotent');
select is((select count(*) from arba_report_reviews),1::bigint,'second opening preserves one review');
select throws_ok($$insert into arba_report_reviews(artifact_id,generation,reviewed_at)
  values (pg_temp.review_id('arba'),1,now()-interval '1 day')$$,'42501',null,'reviewer cannot supply a timestamp');
select throws_ok($$insert into arba_report_reviews(artifact_id,generation,reviewed_by)
  values (pg_temp.review_id('arba'),1,pg_temp.review_id('secretary'))$$,'42501',null,'reviewer cannot impersonate another account');
select throws_ok($$insert into arba_report_reviews(artifact_id,generation)
  values (pg_temp.review_id('exhibitor'),1)$$,'42501',null,'ordinary reports are out of scope');
select throws_ok($$insert into arba_report_reviews(artifact_id,generation)
  values (pg_temp.review_id('queued'),1)$$,'42501',null,'queued ARBA reports cannot be reviewed');
reset role;

select pg_temp.review_actor('secretary');
set local role authenticated;
select is((select count(*) from arba_report_reviews),0::bigint,'a colleague does not inherit another reviewer’s history');
select lives_ok($$insert into arba_report_reviews(artifact_id,generation)
  values (pg_temp.review_id('arba'),1) on conflict do nothing$$, 'assigned secretary saves an independent review');
reset role;

select pg_temp.review_actor('unrelated');
set local role authenticated;
select is((select count(*) from arba_report_reviews),0::bigint,'unrelated account cannot read reviews');
select throws_ok($$insert into arba_report_reviews(artifact_id,generation)
  values (pg_temp.review_id('arba'),1)$$,'42501',null,'unrelated account cannot mark a report reviewed');
reset role;

set local session_replication_role = replica;
update show_report_artifacts set generation=2, storage_path='arba-v2.pdf' where id=pg_temp.review_id('arba');
set local session_replication_role = origin;
select pg_temp.review_actor('owner');
set local role authenticated;
select is((select count(*) from arba_report_reviews where generation=2),0::bigint,'a new generation requires a new review');
select throws_ok($$insert into arba_report_reviews(artifact_id,generation)
  values (pg_temp.review_id('arba'),1) on conflict do nothing$$,'42501',null,'a stale opening cannot mark the new generation');
select lives_ok($$insert into arba_report_reviews(artifact_id,generation)
  values (pg_temp.review_id('arba'),2) on conflict do nothing$$, 'owner can review the new PDF');

reset role;
select * from finish();
rollback;
