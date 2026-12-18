-- Use the same submitted-entry balances as Show Finances and the unpaid report.
CREATE OR REPLACE FUNCTION public.get_show_checkin_roster(p_show_id uuid, p_search text DEFAULT ''::text, p_status text DEFAULT 'all'::text)
 RETURNS TABLE(exhibitor_id uuid, exhibitor_name text, exhibitor_number text, checkin_status text, completed_at timestamp with time zone, balance_due_cents integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_search text := lower(btrim(coalesce(p_search, '')));
  v_status text := lower(btrim(coalesce(p_status, 'all')));
begin
  if not public.user_can_manage_entries(p_show_id)
     and not public.user_can_manage_show_settings(p_show_id) then
    raise exception 'You do not have permission to view this show''s check-in roster.' using errcode = '42501';
  end if;
  if v_status not in ('all', 'balance_due', 'not_started', 'in_progress', 'completed', 'reviewed_by_secretary', 'locked') then
    raise exception 'Invalid check-in status.' using errcode = '22023';
  end if;

  return query
  select
    e.exhibitor_id,
    coalesce(nullif(x.display_name, ''), trim(coalesce(x.first_name, '') || ' ' || coalesce(x.last_name, ''))),
    x.exhibitor_number::text,
    coalesce(r.status, 'not_started'),
    r.completed_at,
    coalesce(balance_summary.total_due_cents, 0)::integer
  from (select distinct entry.exhibitor_id from public.entries entry
        where entry.show_id = p_show_id and show_waves_private.entry_allowed(entry.show_id,entry.species::text,entry.breed)) e
  join public.exhibitors x on x.id = e.exhibitor_id
  left join public.show_checkin_records r
    on r.show_id = p_show_id and r.exhibitor_id = e.exhibitor_id and show_waves_private.record_current(r.show_id,r.wave_id)
  left join (
    select b.exhibitor_id, sum(b.balance_due_cents)::integer as total_due_cents
    from show_finances_private.current_balance_rows(p_show_id) b
    group by b.exhibitor_id
  ) balance_summary on balance_summary.exhibitor_id = e.exhibitor_id
  where true
    and (v_status = 'all' or v_status = 'balance_due' or coalesce(r.status, 'not_started') = v_status)
    and (v_status <> 'balance_due' or coalesce(balance_summary.total_due_cents, 0) > 0)
    and (
      v_search = ''
      or lower(coalesce(x.display_name, '') || ' ' || coalesce(x.first_name, '') || ' ' || coalesce(x.last_name, '') || ' ' || coalesce(x.exhibitor_number::text, '')) like '%' || v_search || '%'
    )
  order by coalesce(nullif(x.display_name, ''), trim(coalesce(x.first_name, '') || ' ' || coalesce(x.last_name, ''))), e.exhibitor_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_show_checkin_roster_page(p_show_id uuid, p_search text DEFAULT ''::text, p_status text DEFAULT 'all'::text, p_after_exhibitor_id uuid DEFAULT NULL::uuid, p_page_size integer DEFAULT 1000)
 RETURNS TABLE(exhibitor_id uuid, exhibitor_name text, exhibitor_number text, checkin_status text, completed_at timestamp with time zone, balance_due_cents integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_search text := lower(btrim(coalesce(p_search, '')));
  v_status text := lower(btrim(coalesce(p_status, 'all')));
begin
  if not public.user_can_manage_entries(p_show_id)
     and not public.user_can_manage_show_settings(p_show_id) then
    raise exception 'You do not have permission to view this show''s check-in roster.' using errcode = '42501';
  end if;
  if v_status not in ('all', 'balance_due', 'not_started', 'in_progress', 'completed', 'reviewed_by_secretary', 'locked') then
    raise exception 'Invalid check-in status.' using errcode = '22023';
  end if;

  return query
  select
    e.exhibitor_id,
    coalesce(nullif(x.display_name, ''), trim(coalesce(x.first_name, '') || ' ' || coalesce(x.last_name, ''))),
    x.exhibitor_number::text,
    coalesce(r.status, 'not_started'),
    r.completed_at,
    coalesce(balance_summary.total_due_cents, 0)::integer
  from (select distinct entry.exhibitor_id from public.entries entry
        where entry.show_id = p_show_id and show_waves_private.entry_allowed(entry.show_id,entry.species::text,entry.breed)) e
  join public.exhibitors x on x.id = e.exhibitor_id
  left join public.show_checkin_records r
    on r.show_id = p_show_id and r.exhibitor_id = e.exhibitor_id and show_waves_private.record_current(r.show_id,r.wave_id)
  left join (
    select b.exhibitor_id, sum(b.balance_due_cents)::integer as total_due_cents
    from show_finances_private.current_balance_rows(p_show_id) b
    group by b.exhibitor_id
  ) balance_summary on balance_summary.exhibitor_id = e.exhibitor_id
  where (p_after_exhibitor_id is null or e.exhibitor_id > p_after_exhibitor_id)
    and (v_status = 'all' or v_status = 'balance_due' or coalesce(r.status, 'not_started') = v_status)
    and (v_status <> 'balance_due' or coalesce(balance_summary.total_due_cents, 0) > 0)
    and (
      v_search = ''
      or lower(coalesce(x.display_name, '') || ' ' || coalesce(x.first_name, '') || ' ' || coalesce(x.last_name, '') || ' ' || coalesce(x.exhibitor_number::text, '')) like '%' || v_search || '%'
    )
  order by e.exhibitor_id
  limit greatest(1, least(coalesce(p_page_size, 1000), 1000));
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_show_checkin_dashboard(p_show_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_records jsonb;
  v_recent jsonb;
  v_pending_changes integer;
  v_unpaid_exhibitors integer;
begin
  if not public.user_can_manage_entries(p_show_id)
     and not public.user_can_manage_show_settings(p_show_id) then
    raise exception 'You do not have permission to view this show''s check-in dashboard.' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'not_started', count(*) filter (where status = 'not_started'),
    'in_progress', count(*) filter (where status = 'in_progress'),
    'completed', count(*) filter (where status = 'completed'),
    'reviewed', count(*) filter (where status = 'reviewed_by_secretary'),
    'locked', count(*) filter (where status = 'locked')
  ) into v_records
  from public.show_checkin_records
  where show_id = p_show_id and show_waves_private.record_current(show_id,wave_id);

  select count(*) into v_pending_changes
  from public.show_checkin_change_requests
  where show_id = p_show_id and status in ('submitted', 'pending_payment', 'pending_review');

  select count(distinct exhibitor_id) into v_unpaid_exhibitors
  from public.get_show_checkin_roster(p_show_id, '', 'balance_due');

  select coalesce(jsonb_agg(item order by completed_at desc), '[]'::jsonb) into v_recent
  from (
    select jsonb_build_object(
      'id', r.id,
      'status', r.status,
      'completed_at', r.completed_at,
      'receipt_sent_at', r.receipt_sent_at,
      'receipt_preference', r.receipt_preference,
      'exhibitor_name', coalesce(nullif(e.display_name, ''), trim(coalesce(e.first_name, '') || ' ' || coalesce(e.last_name, ''))),
      'exhibitor_number', e.exhibitor_number
    ) as item, r.completed_at
    from public.show_checkin_records r
    join public.exhibitors e on e.id = r.exhibitor_id
    where r.show_id = p_show_id and show_waves_private.record_current(r.show_id,r.wave_id) and r.status in ('completed', 'reviewed_by_secretary', 'locked')
    order by r.completed_at desc nulls last
    limit 20
  ) recent;

  return jsonb_build_object(
    'waves_enabled', show_waves_private.enabled(p_show_id),
    'wave_name', (select 'Wave '||wave_number from public.show_waves where id=show_waves_private.active_wave(p_show_id)),
    'records', coalesce(v_records, '{}'::jsonb),
    'pending_change_requests', coalesce(v_pending_changes, 0),
    'unpaid_exhibitors', coalesce(v_unpaid_exhibitors, 0),
    'recent_checkins', v_recent
  );
end;
$function$;
