begin;
set local search_path = public, extensions;
select no_plan();
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000001","role":"authenticated"}', true);

create temporary table correction_ids(key text primary key, id uuid default gen_random_uuid());
insert into correction_ids(key) values ('show'), ('section'), ('exhibitor'), ('other'), ('credit'), ('adjustment'),
  ('payment'), ('extra'), ('reversal'), ('other reversal'), ('online');
create function pg_temp.id(text) returns uuid language sql as $$select id from correction_ids where key = $1$$;
create function pg_temp.finance_row() returns jsonb language sql as $$
  select e from jsonb_array_elements(public.get_show_finances(pg_temp.id('show'))->'exhibitors') e
  where e->>'exhibitor_id' = pg_temp.id('exhibitor')::text;
$$;
create function pg_temp.finance_history() returns jsonb language sql as $$
  select public.get_show_finance_history(pg_temp.id('show'), pg_temp.id('exhibitor'));
$$;

insert into profiles(user_id, display_name) values ('00000000-0000-4000-8000-000000000001', 'Finance Secretary');
insert into shows(id, name) values (pg_temp.id('show'), 'Finance corrections');
insert into exhibitors(id, display_name) values (pg_temp.id('exhibitor'), 'Exhibitor'), (pg_temp.id('other'), 'Other');
insert into show_sections(id, show_id, kind, letter, is_enabled) values
  (pg_temp.id('section'), pg_temp.id('show'), 'open', 'A', true);
insert into show_fee_settings(show_id, currency) values (pg_temp.id('show'), 'usd');
insert into show_section_fee_settings(section_id, fee_per_entry, fur_fee, fee_per_show) values (pg_temp.id('section'), 5, 0, 0);
insert into entries(id, show_id, section_id, exhibitor_id, status, is_fur)
select gen_random_uuid(), pg_temp.id('show'), pg_temp.id('section'), pg_temp.id('exhibitor'), 'entered', false
from generate_series(1,5);
insert into entries(id, show_id, section_id, exhibitor_id, status, is_fur)
values (gen_random_uuid(), pg_temp.id('show'), pg_temp.id('section'), pg_temp.id('other'), 'entered', false);

with new_credit as (
  select public.credit_show_finance_balance(pg_temp.id('show'), pg_temp.id('exhibitor'), 250, 'Five entry credits', pg_temp.id('credit')) r
) insert into correction_ids(key, id) select 'credit event', (r->>'credit_id')::uuid from new_credit;
update entries set scratched_at = now() where id in (
  select id from entries where exhibitor_id = pg_temp.id('exhibitor') order by id limit 4
);
select is((pg_temp.finance_row()->>'due_cents')::int, 250, 'original credit stays recorded after four scratches');
select public.adjust_show_finance_credit(pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('credit event'),
  50, 250, 'Four entries scratched', pg_temp.id('adjustment'));
select is((pg_temp.finance_row()->>'due_cents')::int, 450, 'reducing the credit restores $2 to the balance');
select is((pg_temp.finance_row()->>'credit_cents')::int, 50, 'only the adjusted credit is applied');
select public.adjust_show_finance_credit(pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('credit event'),
  50, 250, 'Four entries scratched', pg_temp.id('adjustment'));
select is((select count(*)::int from show_finances_private.events where kind = 'credit_adjustment' and adjusts_event_id = pg_temp.id('credit event')), 1, 'credit adjustment retry is idempotent');
select throws_ok(format('select public.adjust_show_finance_credit(%L,%L,%L,0,250,%L,gen_random_uuid())',
  pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('credit event'), 'Stale view'), '22023', null, 'stale credit edit rejected');
select is((select (e->>'current_amount_cents')::int from jsonb_array_elements(pg_temp.finance_history()->'events') e where e->>'kind' = 'credit'), 50, 'history exposes the current editable amount');
select is((select e->>'actor_name' from jsonb_array_elements(pg_temp.finance_history()->'events') e where e->>'kind' = 'credit_adjustment'), 'Finance Secretary', 'history includes the actor');

select throws_ok(format('select public.record_checkin_manual_payment(%L,%L,500,%L)',
  pg_temp.id('show'), pg_temp.id('exhibitor'), 'cash'), '22023', null, 'check-in still caps payments');
with receipt as (
  select public.record_show_finance_payment(pg_temp.id('show'), pg_temp.id('exhibitor'), 500, 'cash', now(), 'Cash received', pg_temp.id('payment'), true) r
) insert into correction_ids(key,id) select 'payment receipt', (r->>'payment_id')::uuid from receipt;
select is((pg_temp.finance_row()->>'manual_cents')::int, 500, 'Show Finances records the complete receipt');
select public.record_show_finance_payment(pg_temp.id('show'), pg_temp.id('exhibitor'), 500, 'cash', now(), 'Cash received', pg_temp.id('payment'), true);
select is((pg_temp.finance_row()->>'manual_cents')::int, 500, 'overpayment retry preserves one receipt');
select is((pg_temp.finance_row()->>'due_cents')::int, 0, 'overpayment does not produce a negative amount due');
select is((public.get_show_finances(pg_temp.id('show'))->'summaries'->0->>'overpaid_cents')::int, 50, 'unpaid balance of another exhibitor does not absorb excess');
select is((public.get_show_finances(pg_temp.id('show'))->'summaries'->0->>'club_earned_cents')::int, 450, 'excess is excluded from earned revenue');
with receipt as (
  select public.record_show_finance_payment(pg_temp.id('show'), pg_temp.id('exhibitor'), 100, 'check', now(), 'Received after settlement', pg_temp.id('extra'), true) r
) insert into correction_ids(key,id) select 'extra receipt', (r->>'payment_id')::uuid from receipt;
select is((public.get_show_finances(pg_temp.id('show'))->'summaries'->0->>'overpaid_cents')::int, 150, 'additional money received on a settled balance is recorded as excess');
insert into entry_refunds_private.requests(show_id, payment_id, currency, online_fee_cents, status)
values (pg_temp.id('show'), pg_temp.id('extra receipt'), 'usd', 0, 'prepared');
select throws_ok(format('select public.reverse_show_finance_payment(%L,%L,%L,%L,gen_random_uuid())',
  pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('extra receipt'), 'Refund already open'), '22023', null, 'a receipt with a pending refund cannot be reversed');

select throws_ok(format('select public.reverse_show_finance_payment(%L,%L,%L,%L,gen_random_uuid())',
  pg_temp.id('show'), pg_temp.id('other'), pg_temp.id('payment receipt'), 'Wrong exhibitor'), '22023', null, 'receipt cannot be reversed against the wrong exhibitor');
select public.reverse_show_finance_payment(pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('payment receipt'), 'Entered against the wrong exhibitor', pg_temp.id('reversal'));
select public.reverse_show_finance_payment(pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('payment receipt'), 'Entered against the wrong exhibitor', pg_temp.id('reversal'));
select is((select amount_cents from show_payments where id = pg_temp.id('payment receipt')), 500, 'reversal preserves original receipt amount');
select is((pg_temp.finance_row()->>'manual_cents')::int, 100, 'reversal removes only the selected receipt');
select is((pg_temp.finance_row()->>'due_cents')::int, 350, 'reversal returns the correct amount to outstanding balances');
select is((select (b->>'balance_due_cents')::int from report_show_exhibitor_balances_scoped(pg_temp.id('show'),array[pg_temp.id('section')],false) b where b->>'exhibitor_id'=pg_temp.id('exhibitor')::text), 350, 'reports use the corrected balance');
select throws_ok(format('select public.reverse_show_finance_payment(%L,%L,%L,%L,gen_random_uuid())',
  pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('payment receipt'), 'Already reversed'), '22023', null, 'different request cannot reverse a receipt twice');
select is((select p->>'status' from jsonb_array_elements(pg_temp.finance_history()->'payments') p where p->>'id' = pg_temp.id('payment receipt')::text), 'reversed', 'history displays the reversal');

select manual_entry_balances_private.refresh(pg_temp.id('show'), pg_temp.id('exhibitor'));
select is((pg_temp.finance_row()->>'manual_cents')::int, 100, 'refresh never resurrects a reversed receipt');
update show_exhibitor_balances set paid_manual_cents = 125
where show_id = pg_temp.id('show') and exhibitor_id = pg_temp.id('exhibitor') and source = 'entries';
select is((pg_temp.finance_row()->>'manual_cents')::int, 125, 'new legacy money still reconciles after reversal');
select public.adjust_show_finance_credit(pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('credit event'), 0, 50, 'Remove remaining credit', gen_random_uuid());
select is((pg_temp.finance_row()->>'due_cents')::int, 375, 'zero removes the remaining credit');

insert into show_payments(id, show_id, exhibitor_id, payment_type, payment_method, provider_payment_id, status, amount_cents, total_cents)
values (pg_temp.id('online'), pg_temp.id('show'), pg_temp.id('exhibitor'), 'manual', 'square', 'provider-receipt', 'paid', 100, 100);
select throws_ok(format('select public.reverse_show_finance_payment(%L,%L,%L,%L,gen_random_uuid())',
  pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('online'), 'Provider transaction'), '22023', null, 'provider payment cannot use manual reversal');
select ok(not has_function_privilege('anon', 'public.adjust_show_finance_credit(uuid,uuid,uuid,integer,integer,text,uuid)', 'EXECUTE'), 'anonymous cannot adjust credits');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-000000000009","role":"authenticated"}', true);
select throws_ok(format('select public.reverse_show_finance_payment(%L,%L,%L,%L,gen_random_uuid())',
  pg_temp.id('show'), pg_temp.id('exhibitor'), pg_temp.id('payment receipt'), 'Unauthorized caller'), '42501', null, 'unprivileged account cannot reverse a receipt');
select * from finish();
rollback;
