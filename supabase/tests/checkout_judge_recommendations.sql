begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(26);

create temp table recommendation_fixture (name text primary key, id uuid default gen_random_uuid());
insert into recommendation_fixture (name) values
  ('secretary'), ('buyer'), ('other'), ('show'), ('other-show'), ('blocked-show'),
  ('cart'), ('retry-cart'), ('other-cart'), ('no-survey-cart'), ('blocked-cart'),
  ('judge-one'), ('judge-two'), ('inactive');

create function pg_temp.recommendation_id(p_name text) returns uuid
language sql stable as $$ select id from recommendation_fixture where name = p_name; $$;

create function pg_temp.recommendation_actor(p_name text) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', pg_temp.recommendation_id(p_name)::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object(
    'sub', pg_temp.recommendation_id(p_name), 'role', 'authenticated'
  )::text, true);
end;
$$;

create function pg_temp.recommendation_report() returns jsonb language sql as $$
  select public.get_show_judge_recommendations(pg_temp.recommendation_id('show'));
$$;

insert into auth.users (id, aud, role, email)
select id,'authenticated','authenticated',name||'-'||id||'@example.invalid'
from recommendation_fixture where name in ('secretary','buyer','other');
insert into public.profiles (user_id, display_name)
values (pg_temp.recommendation_id('buyer'), 'Fixture Checkout Buyer')
on conflict (user_id) do update set display_name = excluded.display_name;

insert into public.shows (id, created_by, owner_user_id, name, start_date, end_date, is_published, is_test)
select pg_temp.recommendation_id(name),pg_temp.recommendation_id('secretary'),pg_temp.recommendation_id('secretary'),
  name,current_date,current_date+1,true,true from (values ('show'),('other-show')) v(name);
insert into public.shows (id, created_by, owner_user_id, name, start_date, end_date, is_published, is_test)
values (pg_temp.recommendation_id('blocked-show'),pg_temp.recommendation_id('other'),pg_temp.recommendation_id('secretary'),
  'blocked-show',current_date,current_date+1,true,true);
insert into show_registration_private.judge_recommendation_creators
values (pg_temp.recommendation_id('secretary'));

-- Even an existing survey row must be gated by the current show creator.
insert into show_registration_private.judge_recommendation_surveys (show_id,recommendation_year,enabled,prompt)
values (pg_temp.recommendation_id('blocked-show'),2028,true,'This question should be hidden.');

insert into public.judges (id, name, display_name, is_active, email)
values
  (pg_temp.recommendation_id('judge-one'),'Fixture Avery','Fixture Avery',true,'private-avery@example.invalid'),
  (pg_temp.recommendation_id('judge-two'),'Fixture Morgan','Fixture Morgan',true,'private-morgan@example.invalid'),
  (pg_temp.recommendation_id('inactive'),'Fixture inactive','Fixture inactive',false,'private-inactive@example.invalid');

insert into public.entry_carts (id,user_id,show_id)
values
  (pg_temp.recommendation_id('cart'),pg_temp.recommendation_id('buyer'),pg_temp.recommendation_id('show')),
  (pg_temp.recommendation_id('other-cart'),pg_temp.recommendation_id('other'),pg_temp.recommendation_id('show')),
  (pg_temp.recommendation_id('no-survey-cart'),pg_temp.recommendation_id('buyer'),pg_temp.recommendation_id('other-show')),
  (pg_temp.recommendation_id('blocked-cart'),pg_temp.recommendation_id('buyer'),pg_temp.recommendation_id('blocked-show'));

select pg_temp.recommendation_actor('secretary');
select ok(public.can_manage_show_judge_recommendations(pg_temp.recommendation_id('show')),
  'settings tool is available on a show created by the permitted account');
select ok(not public.can_manage_show_judge_recommendations(pg_temp.recommendation_id('blocked-show')),
  'owning a show cannot replace the creator requirement');
select throws_like($$select public.set_show_judge_recommendations(pg_temp.recommendation_id('blocked-show'),2028,true,'Who should judge?')$$,
  '%unavailable for this show%', 'the settings API enforces the creator requirement');
select throws_like($$select public.get_show_judge_recommendations(pg_temp.recommendation_id('blocked-show'))$$,
  '%unavailable for this show%', 'the reporting API enforces the creator requirement');
select pg_temp.recommendation_actor('other');
select throws_like($$update public.shows set created_by = pg_temp.recommendation_id('secretary')
  where id = pg_temp.recommendation_id('blocked-show')$$,
  '%cannot assign this show creator%', 'staff cannot assign another creator to gain feature access');
select pg_temp.recommendation_actor('secretary');
select lives_ok($$select public.set_show_judge_recommendations(pg_temp.recommendation_id('show'),2028,true,'Who should judge?')$$,
  'show secretary can enable the 2028 question');
select throws_like($$select public.set_show_judge_recommendations(pg_temp.recommendation_id('show'),2028,true,'  ')$$,
  '%Enter a checkout question%', 'checkout wording cannot be blank');
select public.set_show_judge_recommendations(pg_temp.recommendation_id('show'),2028,true,'  Whom should we invite in 2028?  ');
select is(pg_temp.recommendation_report()->>'prompt','Whom should we invite in 2028?',
  'updated wording is returned to settings');
select pg_temp.recommendation_actor('buyer');
select is(public.get_cart_registration_requirements(pg_temp.recommendation_id('blocked-cart')), '{"required":false}'::jsonb,
  'a saved survey for another creator is hidden at checkout');
select throws_like($$select public.save_cart_judge_recommendations(pg_temp.recommendation_id('blocked-cart'),2028,array[]::uuid[],array['Test'])$$,
  '%survey is no longer available%', 'checkout cannot save for a show outside the creator scope');
select is(public.get_cart_registration_requirements(pg_temp.recommendation_id('no-survey-cart')), '{"required":false}'::jsonb,
  'ordinary checkout retains its existing response');
select is(public.get_cart_registration_requirements(pg_temp.recommendation_id('cart'))#>>'{judge_recommendations,prompt}',
  'Whom should we invite in 2028?', 'checkout returns the edited question');
select is(public.get_cart_registration_requirements(pg_temp.recommendation_id('cart'))#>>'{judge_recommendations,year}','2028',
  'checkout returns the enabled year');
select ok(exists (
  select 1 from jsonb_array_elements(public.get_cart_registration_requirements(pg_temp.recommendation_id('cart'))#>'{judge_recommendations,judges}') j
  where j->>'name'='Fixture Avery' and not(j ? 'email')
), 'only public-facing judge details are returned');
select ok(not exists (
  select 1 from jsonb_array_elements(public.get_cart_registration_requirements(pg_temp.recommendation_id('cart'))#>'{judge_recommendations,judges}') j
  where j->>'name'='Fixture inactive'
), 'inactive judges are omitted from the directory');
select throws_like($$select public.get_cart_registration_requirements(pg_temp.recommendation_id('other-cart'))$$,
  '%do not have access to this cart%', 'households cannot read another cart');
select throws_like($$select public.save_cart_judge_recommendations(pg_temp.recommendation_id('other-cart'),2028,array[]::uuid[],array['Test'])$$,
  '%do not have access to this cart%', 'households cannot submit for another cart');
select throws_like($$select public.save_cart_judge_recommendations(pg_temp.recommendation_id('cart'),2028,array[pg_temp.recommendation_id('inactive')],array[]::text[])$$,
  '%no longer listed%', 'directory nominations must be active');
select throws_like($$select pg_temp.recommendation_report()$$, '%unavailable for this show%', 'checkout participants cannot read results');
select lives_ok($$select public.save_cart_judge_recommendations(pg_temp.recommendation_id('cart'),2028,
  array[pg_temp.recommendation_id('judge-one'),pg_temp.recommendation_id('judge-two'),pg_temp.recommendation_id('judge-one')],
  array[' fixture  avery ',' New Judge ','new judge'])$$, 'checkout saves multiple picks and free-typed names');
select ok(not (public.get_cart_registration_requirements(pg_temp.recommendation_id('cart')) ? 'judge_recommendations'),
  'a saved checkout response is not prompted again on retry');

select pg_temp.recommendation_actor('secretary');
select is(jsonb_array_length(pg_temp.recommendation_report()->'responses'),0,'abandoned checkouts do not enter the report');
update public.entry_carts set status = 'submitted' where id = pg_temp.recommendation_id('cart');
select is(jsonb_array_length(pg_temp.recommendation_report()#>'{responses,0,suggestions}'),3,
  'a submitted response counts each person or unique write-in once');
select is(pg_temp.recommendation_report()#>>'{responses,0,respondent_name}','Fixture Checkout Buyer',
  'report includes the respondent name from checkout');
insert into public.entry_carts (id,user_id,show_id) values
  (pg_temp.recommendation_id('retry-cart'),pg_temp.recommendation_id('buyer'),pg_temp.recommendation_id('show'));
select pg_temp.recommendation_actor('buyer');
select public.save_cart_judge_recommendations(pg_temp.recommendation_id('retry-cart'),2028,array[]::uuid[],array['Another Judge']);
update public.entry_carts set status='submitted' where id=pg_temp.recommendation_id('retry-cart');
select pg_temp.recommendation_actor('secretary');
select is(jsonb_array_length(pg_temp.recommendation_report()->'responses'),1,
  'only one completed response per household and year counts');
select public.set_show_judge_recommendations(pg_temp.recommendation_id('show'),2028,false,'Whom should we invite in 2028?');
select pg_temp.recommendation_actor('other');
select ok(not (public.get_cart_registration_requirements(pg_temp.recommendation_id('other-cart')) ? 'judge_recommendations'),
  'disabling the question leaves other checkout requirements intact');

select * from finish();
rollback;
