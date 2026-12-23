begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(10);

create temporary table coop_fixture (name text primary key, id uuid not null default gen_random_uuid());
insert into coop_fixture (name) values ('staff'), ('buyer'), ('show'), ('section'), ('first'), ('second'), ('late'), ('a'), ('b'), ('c'), ('d'), ('extra');
create function pg_temp.coop_id(text) returns uuid language sql stable as $$
  select id from coop_fixture where name = $1;
$$;
grant select on coop_fixture to authenticated;
insert into auth.users(id, aud, role, email)
select id, 'authenticated', 'authenticated', id || '@example.invalid'
from coop_fixture where name in ('staff', 'buyer');
insert into public.shows(id, created_by, owner_user_id, name, start_date, end_date, is_published, is_test)
values (pg_temp.coop_id('show'), pg_temp.coop_id('staff'), pg_temp.coop_id('staff'), 'Meat pen coop fixture', current_date, current_date, true, true);
insert into meat_pens_private.enabled_shows values (pg_temp.coop_id('show'));
insert into public.show_sections(id, show_id, letter, display_name, kind, breed_scope, allow_meat_classes)
values (pg_temp.coop_id('section'), pg_temp.coop_id('show'), 'A', 'Youth Meat Pen', 'youth', 'meat_only', true);
insert into public.show_commercial_classes(show_id, class_code, display_name, is_enabled)
values (pg_temp.coop_id('show'), 'meat_pen', 'Meat Pens', true);
insert into public.breeds(name, species, class_system, is_active)
select 'New Zealand', 'rabbit', 'six', true where not exists (
  select 1 from public.breeds where name = 'New Zealand' and species = 'rabbit' and is_active
);
insert into public.exhibitors(id, display_name, owner_user_id, email, exhibitor_number, is_active, is_test)
values (pg_temp.coop_id('first'), 'Pen Exhibitor', pg_temp.coop_id('buyer'), 'first-pen@example.invalid', 998930, true, true),
       (pg_temp.coop_id('second'), 'Single Pen Exhibitor', pg_temp.coop_id('buyer'), 'second-pen@example.invalid', 998931, true, true),
       (pg_temp.coop_id('late'), 'Late Pen Exhibitor', pg_temp.coop_id('buyer'), 'late-pen@example.invalid', 998929, true, true);
insert into public.entries(id, show_id, section_id, exhibitor_user_id, exhibitor_id, species, breed, tattoo, class_name, status, created_at, meat_pen_tattoos)
select pg_temp.coop_id(k), pg_temp.coop_id('show'), pg_temp.coop_id('section'), pg_temp.coop_id('buyer'), pg_temp.coop_id(who),
  'rabbit', 'New Zealand', 'Pending', 'Meat Pen', 'entered', now() + step * interval '1 second', '{}'::text[]
from (values ('b','first',2),('a','first',1),('c','second',3)) f(k,who,step);

select set_config('request.jwt.claim.sub', pg_temp.coop_id('buyer')::text,true);
set local role authenticated;
select throws_like($$select public.assign_show_meat_pen_coop_numbers(pg_temp.coop_id('show'))$$,
  '%management permission%', 'exhibitors cannot assign numbers');
reset role;

select is(meat_pens_private.assign_coop_numbers(pg_temp.coop_id('show')),3,'assigns every pen without an animal ID');
select is((select coop_number from public.show_meat_pen_coop_numbers where entry_id=pg_temp.coop_id('a')),
  '1 A','first submitted pen receives A');
select is((select coop_number from public.show_meat_pen_coop_numbers where entry_id=pg_temp.coop_id('b')),
  '1 B','second submitted pen shares the base number and receives B');
select is((select coop_number from public.show_meat_pen_coop_numbers where entry_id=pg_temp.coop_id('c')),
  '2 A','a single pen receives the next sequential number and A');
select is(meat_pens_private.assign_coop_numbers(pg_temp.coop_id('show')),0,'retry preserves existing numbers');

set local role authenticated;
select is((select count(*)::int from public.show_meat_pen_coop_numbers where show_id=pg_temp.coop_id('show')),
  0,'pen assignments are restricted to show staff');
reset role;
insert into public.entries(id, show_id, section_id, exhibitor_user_id, exhibitor_id, species, breed, tattoo, class_name, status, meat_pen_tattoos)
values (pg_temp.coop_id('d'),pg_temp.coop_id('show'),pg_temp.coop_id('section'),pg_temp.coop_id('buyer'),pg_temp.coop_id('late'),
  'rabbit','New Zealand','Pending','Meat Pen','entered','{}');
select is(meat_pens_private.assign_coop_numbers(pg_temp.coop_id('show')),1,'can assign a later exhibitor without changing existing labels');
select is((select coop_number from public.show_meat_pen_coop_numbers where entry_id=pg_temp.coop_id('d')),
  '3 A','the late exhibitor follows the existing bases regardless of their exhibitor number');
insert into public.entries(id, show_id, section_id, exhibitor_user_id, exhibitor_id, species, breed, tattoo, class_name, status, meat_pen_tattoos)
values (pg_temp.coop_id('extra'),pg_temp.coop_id('show'),pg_temp.coop_id('section'),pg_temp.coop_id('buyer'),pg_temp.coop_id('first'),
  'rabbit','New Zealand','Pending','Meat Pen','entered','{}');
select throws_like($$select meat_pens_private.assign_coop_numbers(pg_temp.coop_id('show'))$$,
  '%no available A/B slot%', 'unexpected third pen fails without renumbering');

select * from finish();
rollback;
