begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(10);

create temporary table secretary_fixture (
  name text primary key,
  id uuid not null default gen_random_uuid()
);
insert into secretary_fixture (name) values
  ('show'), ('other-show'), ('first-assignment'), ('second-assignment'),
  ('owner'), ('first'), ('second'), ('superintendent'), ('clerk'), ('outsider'),
  ('first-exhibitor'), ('superintendent-exhibitor');

create function pg_temp.secretary_id(text) returns uuid language sql stable as $$
  select id from secretary_fixture where name = $1;
$$;
grant select on secretary_fixture to authenticated;

insert into auth.users (id, aud, role, email, raw_user_meta_data)
select id, 'authenticated', 'authenticated', id || '@example.invalid',
  jsonb_build_object('full_name', initcap(name))
from secretary_fixture
where name in ('owner', 'first', 'second', 'superintendent', 'clerk', 'outsider');

insert into public.shows
  (id, created_by, owner_user_id, name, start_date, end_date, is_published, is_test)
select id, pg_temp.secretary_id('owner'), pg_temp.secretary_id('owner'),
  name, current_date, current_date, true, true
from secretary_fixture where name in ('show', 'other-show');

insert into public.exhibitors
  (id, owner_user_id, display_name, address_line1, city, state, zip, email, phone, arba_number, is_test)
values
  (pg_temp.secretary_id('first-exhibitor'), pg_temp.secretary_id('first'),
    'Exhibitor Name', '10 First Street', 'Lafayette', 'IN', '47901',
    'first@example.invalid', '555-0101', null, true),
  (pg_temp.secretary_id('superintendent-exhibitor'), pg_temp.secretary_id('superintendent'),
    'Superintendent Name', null, null, null, null,
    'superintendent@example.invalid', null, 'ARBA-100', true);

insert into public.role_assignments
  (id, user_id, show_id, role, exhibitor_id, staff_name, created_at)
values
  (pg_temp.secretary_id('second-assignment'), pg_temp.secretary_id('second'),
    pg_temp.secretary_id('show'), 'admin', null, null, now()),
  (pg_temp.secretary_id('first-assignment'), pg_temp.secretary_id('first'),
    pg_temp.secretary_id('show'), 'admin', pg_temp.secretary_id('first-exhibitor'),
    'First Secretary', now() - interval '1 day'),
  (gen_random_uuid(), pg_temp.secretary_id('superintendent'),
    pg_temp.secretary_id('show'), 'superintendent',
    pg_temp.secretary_id('superintendent-exhibitor'), null, now()),
  (gen_random_uuid(), pg_temp.secretary_id('clerk'),
    pg_temp.secretary_id('show'), 'reporting_clerk', null, null, now()),
  (gen_random_uuid(), pg_temp.secretary_id('outsider'),
    pg_temp.secretary_id('other-show'), 'admin', null, null, now());

select set_config('request.jwt.claim.sub', pg_temp.secretary_id('owner')::text, true);
set local role authenticated;

select is(
  (select array_agg(c.assignment_id order by c.ordinality)
   from public.show_secretary_contact_options(pg_temp.secretary_id('show')) with ordinality c),
  array[pg_temp.secretary_id('first-assignment'), pg_temp.secretary_id('second-assignment')],
  'the owner sees only this show’s secretaries ordered by first assignment'
);
select results_eq(
  $$select name, address, email, phone
    from public.show_secretary_contact_options(pg_temp.secretary_id('show'))
    where assignment_id = pg_temp.secretary_id('first-assignment')$$,
  $$values ('First Secretary'::text, E'10 First Street\nLafayette IN 47901'::text,
    'first@example.invalid'::text, '555-0101'::text)$$,
  'the picker uses staff name and linked exhibitor contact details'
);
select results_eq(
  $$select name, address, email, phone
    from public.show_secretary_contact_options(pg_temp.secretary_id('show'))
    where assignment_id = pg_temp.secretary_id('second-assignment')$$,
  $$values ('Second'::text, null::text,
    pg_temp.secretary_id('second') || '@example.invalid', null::text)$$,
  'a secretary without an exhibitor profile still appears with their account details'
);
select results_eq(
  $$select secretary_name, superintendent_name, superintendent_arba_number
    from public.show_role_contact_defaults(pg_temp.secretary_id('show'))$$,
  $$values ('Second'::text, 'Superintendent Name'::text, 'ARBA-100'::text)$$,
  'closeout retains its existing secretary and superintendent defaults'
);
reset role;

select set_config('request.jwt.claim.sub', pg_temp.secretary_id('clerk')::text, true);
set local role authenticated;
select is((select count(*) from public.show_secretary_contact_options(pg_temp.secretary_id('show'))),
  2::bigint, 'an assigned reporting clerk can use the picker');
select throws_ok(
  $$select * from public.show_secretary_contact_options(pg_temp.secretary_id('other-show'))$$,
  '42501', null, 'a reporting clerk cannot load another show’s contacts'
);
reset role;

select set_config('request.jwt.claim.sub', pg_temp.secretary_id('outsider')::text, true);
set local role authenticated;
select throws_ok(
  $$select * from public.show_secretary_contact_options(pg_temp.secretary_id('show'))$$,
  '42501', null, 'staff assigned elsewhere cannot load this show’s contacts'
);
select throws_ok(
  $$select * from public.show_role_contact_defaults(pg_temp.secretary_id('show'))$$,
  '42501', null, 'closeout continues to require show staff permissions'
);
reset role;

select ok(not has_function_privilege('anon', 'public.show_secretary_contact_options(uuid)', 'EXECUTE'),
  'anonymous users cannot call the picker function');
select ok(not has_schema_privilege('anon', 'show_staff_private', 'USAGE'),
  'anonymous users cannot access the private contact function');

select * from finish();
rollback;
