alter table show_finances_private.events
  add column adjusts_event_id uuid references show_finances_private.events(id),
  add column previous_amount_cents integer,
  drop constraint events_kind_check,
  add constraint events_kind_check check (
    kind in ('payment', 'credit', 'allocation', 'payment_reversal', 'credit_adjustment')
  ),
  add constraint events_correction_details_check check (
    case when kind = 'credit_adjustment' then
      adjusts_event_id is not null and previous_amount_cents is not null and previous_amount_cents >= 0
    else adjusts_event_id is null and previous_amount_cents is null end
    and (kind <> 'payment_reversal' or payment_id is not null)
  );

create unique index show_finance_one_reversal_per_payment
  on show_finances_private.events(payment_id) where kind = 'payment_reversal';
create index show_finance_credit_adjustment_target
  on show_finances_private.events(adjusts_event_id) where kind = 'credit_adjustment';

-- Preserve the installed refresh logic for scratch offsets, cart allocations,
-- and reviewed quotes. Apply the correction ledger where receipts are totaled.
do $migration$
declare
  body text := pg_get_functiondef('manual_entry_balances_private.refresh(uuid,uuid)'::regprocedure);
  old_credits constant text := $old$
 select coalesce(sum(amount_cents),0) into v_credit from show_finances_private.events
 where show_id=p_show and exhibitor_id=p_exhibitor and kind='credit';$old$;
  old_manual constant text := 'greatest(0,coalesce(b.paid_manual_cents,0)-v_original_manual-v_direct_manual)';
  snapshot_key constant text := '''finance_credit_cents'',v_credit';
begin
  if position('v_credit integer;' in body) = 0
    or position(old_credits in body) = 0
    or position(old_manual in body) = 0
    or position(' insert into show_finances_private.legacy_receipts' in body) = 0
    or position(snapshot_key in body) = 0 then
    raise exception 'Unexpected manual balance refresh definition';
  end if;

  body := replace(body, 'v_credit integer;', 'v_credit integer; v_reversed_manual bigint;');
  body := replace(body, old_credits, '');
  body := replace(body, ' insert into show_finances_private.legacy_receipts', $new$
 select coalesce(sum(amount_cents) filter (where kind='payment_reversal'),0),
  coalesce(sum(amount_cents-coalesce(previous_amount_cents,0))
    filter (where kind in ('credit','credit_adjustment')),0)
 into v_reversed_manual,v_credit
 from show_finances_private.events where show_id=p_show and exhibitor_id=p_exhibitor;

 -- Subtract newly reversed receipts from the previous snapshot before
 -- inferring legacy money, or the next refresh would bring them back.
 insert into show_finances_private.legacy_receipts$new$);
  body := replace(body, old_manual, $new$greatest(0,coalesce(b.paid_manual_cents,0)-v_original_manual-v_direct_manual
    -greatest(0,v_reversed_manual-coalesce((b.fee_snapshot->>'reversed_manual_cents')::bigint,0)))$new$);
  body := replace(body, snapshot_key, snapshot_key || ',''reversed_manual_cents'',v_reversed_manual');
  execute body;
end;
$migration$;

-- A direct, externally recorded receipt can be reversed by a secretary.
-- Payments allocated from a checkout and payments with processor activity
-- keep their existing refund workflow.
create function show_finances_private.can_reverse_manual_payment(p public.show_payments)
returns boolean language sql stable set search_path = '' as $$
  select coalesce(
    p.payment_type = 'manual' and p.status = 'paid'
    and p.cart_id is null and p.entry_cart_id is null and p.payment_session_id is null
    and nullif(p.provider_payment_id, '') is null
    and nullif(p.payment_intent_id, '') is null and nullif(p.stripe_payment_intent_id, '') is null
    and nullif(p.checkout_session_id, '') is null and nullif(p.stripe_checkout_session_id, '') is null
    and nullif(p.metadata->>'payment_session_id', '') is null
    and nullif(p.provider_refund_id, '') is null
    and coalesce(p.refunded_cents, 0) = 0 and p.refunded_at is null
    and not exists (select 1 from entry_refunds_private.requests r
      where r.payment_id = p.id and r.status <> 'failed')
    and greatest(coalesce(p.amount_cents, 0), coalesce(p.total_cents, 0)) > 0,
    false
  );
$$;
revoke all on function show_finances_private.can_reverse_manual_payment(public.show_payments)
  from public, anon, authenticated;

create function public.reverse_show_finance_payment(
  p_show_id uuid, p_exhibitor_id uuid, p_payment_id uuid, p_reason text, p_request_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  existing show_finances_private.events;
  receipt public.show_payments;
  balance_id uuid;
  reason text := btrim(coalesce(p_reason, ''));
begin
  perform show_finances_private.authorize(p_show_id);
  if p_request_id is null or p_payment_id is null or length(reason) not between 5 and 500 then
    raise exception 'Select a payment and enter a reason (5–500 characters).' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('finance-request:' || p_request_id::text, 0));
  select * into existing from show_finances_private.events where request_id = p_request_id;
  if found then
    if existing.show_id is distinct from p_show_id or existing.exhibitor_id is distinct from p_exhibitor_id
      or existing.kind <> 'payment_reversal' or existing.payment_id is distinct from p_payment_id
      or existing.reason <> reason then
      raise exception 'This request was already used for a different transaction.' using errcode = '22023';
    end if;
    return jsonb_build_object('reversal_id', existing.id);
  end if;

  -- Serialize against refund preparation/completion before locking the balance.
  perform pg_advisory_xact_lock(hashtextextended('entry-refund:' || p_show_id::text || ':' || p_exhibitor_id::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('checkin-fee:' || p_show_id::text || ':' || p_exhibitor_id::text, 0));
  -- Refresh first to record any legacy money while this receipt still counts.
  perform manual_entry_balances_private.refresh(p_show_id, p_exhibitor_id);
  select b.id into balance_id from public.show_exhibitor_balances b
  where b.show_id = p_show_id and b.exhibitor_id = p_exhibitor_id and b.source = 'entries' for update;
  select * into receipt from public.show_payments
  where id = p_payment_id and show_id = p_show_id and exhibitor_id = p_exhibitor_id for update;
  if not found or balance_id is null
    or (receipt.balance_id is not null and receipt.balance_id <> balance_id)
    or not show_finances_private.can_reverse_manual_payment(receipt) then
    raise exception 'This payment is no longer eligible for reversal.' using errcode = '22023';
  end if;

  insert into show_finances_private.events(
    show_id, exhibitor_id, actor_user_id, kind, amount_cents, reason, payment_id, request_id
  ) values (
    p_show_id, p_exhibitor_id, auth.uid(), 'payment_reversal',
    greatest(coalesce(receipt.amount_cents, 0), coalesce(receipt.total_cents, 0)),
    reason, p_payment_id, p_request_id
  ) returning * into existing;
  update public.show_payments set status = 'cancelled', payment_status = 'cancelled' where id = p_payment_id;
  perform manual_entry_balances_private.refresh(p_show_id, p_exhibitor_id);
  return jsonb_build_object('reversal_id', existing.id);
end;
$$;

create function public.adjust_show_finance_credit(
  p_show_id uuid, p_exhibitor_id uuid, p_credit_id uuid, p_amount_cents integer,
  p_previous_amount_cents integer, p_reason text, p_request_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  existing show_finances_private.events;
  credit show_finances_private.events;
  current_amount integer;
  due integer;
  reason text := btrim(coalesce(p_reason, ''));
begin
  perform show_finances_private.authorize(p_show_id);
  if p_credit_id is null or p_request_id is null or p_amount_cents is null or p_amount_cents < 0
    or p_previous_amount_cents is null or p_previous_amount_cents < 0
    or p_amount_cents = p_previous_amount_cents or length(reason) not between 5 and 500 then
    raise exception 'Enter a different credit amount and a reason (5–500 characters).' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('finance-request:' || p_request_id::text, 0));
  select * into existing from show_finances_private.events where request_id = p_request_id;
  if found then
    if existing.show_id is distinct from p_show_id or existing.exhibitor_id is distinct from p_exhibitor_id
      or existing.kind <> 'credit_adjustment' or existing.adjusts_event_id is distinct from p_credit_id
      or existing.amount_cents <> p_amount_cents or existing.previous_amount_cents <> p_previous_amount_cents
      or existing.reason <> reason then
      raise exception 'This request was already used for a different transaction.' using errcode = '22023';
    end if;
    return jsonb_build_object('adjustment_id', existing.id);
  end if;

  perform pg_advisory_xact_lock(hashtextextended('checkin-fee:' || p_show_id::text || ':' || p_exhibitor_id::text, 0));
  select * into credit from show_finances_private.events
  where id = p_credit_id and show_id = p_show_id and exhibitor_id = p_exhibitor_id and kind = 'credit';
  if not found then
    raise exception 'This manual credit was not found.' using errcode = '22023';
  end if;
  select credit.amount_cents + coalesce(sum(amount_cents - previous_amount_cents), 0)
  into current_amount from show_finances_private.events
  where adjusts_event_id = credit.id and kind = 'credit_adjustment';
  if current_amount <> p_previous_amount_cents then
    raise exception 'The credit changed. Reopen payment history and try again.' using errcode = '22023';
  end if;

  perform manual_entry_balances_private.refresh(p_show_id, p_exhibitor_id);
  select b.balance_due_cents into due from public.show_exhibitor_balances b
  where b.show_id = p_show_id and b.exhibitor_id = p_exhibitor_id and b.source = 'entries' for update;
  if not found or p_amount_cents - current_amount > due then
    raise exception 'The credit increase cannot exceed the outstanding balance.' using errcode = '22023';
  end if;

  insert into show_finances_private.events(
    show_id, exhibitor_id, actor_user_id, kind, amount_cents, previous_amount_cents,
    adjusts_event_id, reason, request_id
  ) values (
    p_show_id, p_exhibitor_id, auth.uid(), 'credit_adjustment', p_amount_cents, current_amount,
    credit.id, reason, p_request_id
  ) returning * into existing;
  perform manual_entry_balances_private.refresh(p_show_id, p_exhibitor_id);
  return jsonb_build_object('adjustment_id', existing.id);
end;
$$;

revoke all on function public.reverse_show_finance_payment(uuid,uuid,uuid,text,uuid),
  public.adjust_show_finance_credit(uuid,uuid,uuid,integer,integer,text,uuid) from public, anon;
grant execute on function public.reverse_show_finance_payment(uuid,uuid,uuid,text,uuid),
  public.adjust_show_finance_credit(uuid,uuid,uuid,integer,integer,text,uuid) to authenticated, service_role;

create function public.record_show_finance_payment(p_show_id uuid,p_exhibitor_id uuid,p_amount_cents integer,
 p_method text,p_paid_at timestamptz,p_reference text,p_request_id uuid,p_allow_overpayment boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare b public.show_exhibitor_balances; ev show_finances_private.events; pid uuid;
 m text:=lower(btrim(p_method)); v_payload jsonb;
begin
 perform show_finances_private.authorize(p_show_id);
 if p_request_id is null or p_amount_cents is null or p_amount_cents<=0 or m is null
  or m not in ('cash','check','paypal','venmo','zelle','digital','stripe','square','other')
  or p_paid_at is null or p_paid_at>now()+interval '5 minutes'
  or length(coalesce(p_reference,''))>500 then raise exception 'Enter a valid amount, method, receipt date and reference.' using errcode='22023'; end if;
 v_payload:=jsonb_build_object('method',m,'paid_at',p_paid_at,'reference',btrim(coalesce(p_reference,'')));
 perform pg_advisory_xact_lock(hashtextextended('finance-request:'||p_request_id::text,0));
 select * into ev from show_finances_private.events where request_id=p_request_id;
 if found then
  if ev.show_id<>p_show_id or ev.exhibitor_id<>p_exhibitor_id or ev.kind<>'payment'
   or ev.amount_cents<>p_amount_cents or ev.details<>v_payload then raise exception 'This request was already used for a different transaction.' using errcode='22023'; end if;
  return jsonb_build_object('payment_id',ev.payment_id,'amount_cents',ev.amount_cents);
 end if;
 perform pg_advisory_xact_lock(hashtextextended('checkin-fee:'||p_show_id::text||':'||p_exhibitor_id::text,0));
 perform manual_entry_balances_private.refresh(p_show_id,p_exhibitor_id);
 select * into b from public.show_exhibitor_balances where show_id=p_show_id and exhibitor_id=p_exhibitor_id and source='entries' for update;
 if not found or (b.balance_due_cents<=0 and (p_allow_overpayment is not true
  or (coalesce(b.entry_count,0)=0 and coalesce(b.fur_count,0)=0 and b.calculated_total_cents=0
   and b.paid_online_cents=0 and b.paid_manual_cents=0))) then
  raise exception 'This exhibitor does not have an eligible submitted-entry balance.' using errcode='22023';
 end if;
 if p_amount_cents>b.balance_due_cents and p_allow_overpayment is not true then raise exception 'Payment amount cannot exceed the outstanding balance. Refresh and try again.' using errcode='22023'; end if;
 insert into public.show_payments(show_id,exhibitor_id,balance_id,currency,status,payment_status,payment_method,payment_method_type,
  payment_type,provider,amount_cents,total_cents,platform_fee_percent,platform_fee_cents,platform_fee_amount_cents,online_fee_cents,paid_at,metadata)
 values(p_show_id,p_exhibitor_id,b.id,b.currency,'paid','paid',m,m,'manual',m,p_amount_cents,p_amount_cents,0,0,0,0,p_paid_at,
  jsonb_build_object('reference',btrim(coalesce(p_reference,'')),'source','show_finances','recorded_by',auth.uid(),'receipt_preference','no_receipt')) returning id into pid;
 insert into show_finances_private.events(show_id,exhibitor_id,actor_user_id,kind,amount_cents,reason,payment_id,request_id,details)
 values(p_show_id,p_exhibitor_id,auth.uid(),'payment',p_amount_cents,btrim(coalesce(p_reference,'')),pid,p_request_id,v_payload);
 perform manual_entry_balances_private.refresh(p_show_id,p_exhibitor_id);
 return jsonb_build_object('payment_id',pid,'amount_cents',p_amount_cents);
end $$;

-- The existing seven-argument writer (including Check-In) keeps its balance
-- cap. Show Finances opts in to overpayment with the additional named argument.
create or replace function public.record_show_finance_payment(
  p_show_id uuid, p_exhibitor_id uuid, p_amount_cents integer,
  p_method text, p_paid_at timestamptz, p_reference text, p_request_id uuid
)
returns jsonb language sql security definer set search_path = '' as $$
  select public.record_show_finance_payment(
    p_show_id, p_exhibitor_id, p_amount_cents, p_method, p_paid_at, p_reference, p_request_id, false
  );
$$;
revoke all on function public.record_show_finance_payment(uuid,uuid,integer,text,timestamptz,text,uuid,boolean)
  from public, anon;
grant execute on function public.record_show_finance_payment(uuid,uuid,integer,text,timestamptz,text,uuid,boolean)
  to authenticated, service_role;

create or replace function public.get_show_finance_history(p_show_id uuid,p_exhibitor_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform show_finances_private.authorize(p_show_id);
 return jsonb_build_object('events',coalesce((select jsonb_agg((to_jsonb(e)-'request_id') || jsonb_strip_nulls(jsonb_build_object(
   'actor_name', case when e.kind in ('payment_reversal','credit_adjustment') then
     (select nullif(btrim(pr.display_name),'') from public.profiles pr
      where pr.user_id=e.actor_user_id limit 1) end,
   'current_amount_cents', case when e.kind='credit' then e.amount_cents +
     (select coalesce(sum(a.amount_cents-a.previous_amount_cents),0)
      from show_finances_private.events a where a.adjusts_event_id=e.id and a.kind='credit_adjustment') end
   )) order by e.created_at desc,e.id) from show_finances_private.events e
  where show_id=p_show_id and exhibitor_id=p_exhibitor_id),'[]'),
 'payments',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'original_exhibitor_id',p.exhibitor_id,
   'payer_name',coalesce(nullif(ex.showing_name,''),nullif(ex.display_name,''),concat_ws(' ',ex.first_name,ex.last_name)),
   'amount_cents',coalesce(p.amount_cents,p.total_cents,0),'refunded_cents',coalesce(p.refunded_cents,0),'currency',p.currency,
   'status',case when exists(select 1 from show_finances_private.events rv
    where rv.payment_id=p.id and rv.kind='payment_reversal') then 'reversed' else p.status end,
   'can_reverse',p.exhibitor_id=p_exhibitor_id and show_finances_private.can_reverse_manual_payment(p)
    and exists(select 1 from public.show_exhibitor_balances b
     where b.show_id=p_show_id and b.exhibitor_id=p_exhibitor_id and b.source='entries'
       and (p.balance_id is null or p.balance_id=b.id)),
   'method',coalesce(p.payment_method,p.provider),'recorded_externally',p.payment_type='manual',
   'reference',p.metadata->>'reference','paid_at',p.paid_at,'created_at',p.created_at,'balance_id',p.balance_id)
  order by p.created_at desc,p.id) from public.show_payments p left join public.exhibitors ex on ex.id=p.exhibitor_id
  where p.show_id=p_show_id and coalesce(p.payment_type,'')<>'legacy_cart_parent'
   and (p.exhibitor_id=p_exhibitor_id or p.balance_id in (
    select (a->>'balance_id')::uuid from public.show_exhibitor_balances b cross join lateral jsonb_array_elements(coalesce(b.fee_snapshot->'payment_allocations','[]')) a
    where b.show_id=p_show_id and b.exhibitor_id=p_exhibitor_id and b.source='entries' and (coalesce((a->>'paid_online_cents')::integer,0)<>0 or coalesce((a->>'paid_manual_cents')::integer,0)<>0 or coalesce((a->>'refunded_cents')::integer,0)<>0)))),'[]'),
 'allocations',coalesce((select jsonb_agg(a) from public.show_exhibitor_balances b cross join lateral jsonb_array_elements(coalesce(b.fee_snapshot->'payment_allocations','[]')) a where b.show_id=p_show_id and b.exhibitor_id=p_exhibitor_id and b.source='entries' and (coalesce((a->>'paid_online_cents')::integer,0)<>0 or coalesce((a->>'paid_manual_cents')::integer,0)<>0 or coalesce((a->>'refunded_cents')::integer,0)<>0)),'[]'));
end $$;

-- Show money held above each exhibitor's charges separately from earnings.
-- An unpaid balance elsewhere in the show must not mask that excess.
do $migration$
declare
  body text := pg_get_functiondef('show_finances_private.summary(uuid,jsonb)'::regprocedure);
  total_anchor constant text := 'sum(refunded_cents) refunded_cents,sum(due_cents) due_cents';
  display_anchor constant text := 'coalesce(b.due_cents,0) due_cents,';
  earned_anchor constant text := '-coalesce(b.refunded_cents,0)-coalesce(r.refunded_online_fee,0)-coalesce(f.fee_cost,0)';
begin
  if position(total_anchor in body) = 0 or position(display_anchor in body) = 0
    or position(earned_anchor in body) = 0 then
    raise exception 'Unexpected show finance summary definition';
  end if;
  body := replace(body,total_anchor,total_anchor || ',
   sum(greatest(0,coalesce(online_cents,0)+coalesce(manual_cents,0)
    -coalesce(refunded_cents,0)-coalesce(charges_cents,0))) overpaid_cents');
  body := replace(body,display_anchor,display_anchor || '
   coalesce(b.overpaid_cents,0) overpaid_cents,');
  body := replace(body,earned_anchor,earned_anchor || '-coalesce(b.overpaid_cents,0)');
  execute body;
end;
$migration$;

notify pgrst, 'reload schema';
