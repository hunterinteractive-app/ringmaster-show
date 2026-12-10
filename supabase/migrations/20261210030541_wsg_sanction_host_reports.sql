-- Exclude WSG from the two existing breed report recipient lookups.
CREATE OR REPLACE FUNCTION public.prepare_club_delivery_targets(p_show_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  /*
   * Normalize legacy national breed-club sanction values.
   *
   * STATE CLUB and STATE BREED CLUB remain unchanged because they fall
   * through to the ELSE branch.
   */
  update public.show_sanctions
  set sanctioning_body = case
    when upper(trim(coalesce(sanctioning_body, ''))) = 'NATIONAL'
      then 'NATIONAL CLUB'

    when lower(trim(coalesce(sanctioning_body, ''))) = 'breed'
      then 'NATIONAL CLUB'

    when sanctioning_body is null
      then 'NATIONAL CLUB'

    when trim(sanctioning_body) = ''
      then 'NATIONAL CLUB'

    else upper(trim(sanctioning_body))
  end
  where show_id = p_show_id
    and upper(trim(coalesce(sanctioning_body, ''))) <> 'ARBA';

  /*
   * Fill missing national breed-club names from breed_clubs.
   */
  update public.show_sanctions ss
  set club_name = bc.club_name
  from public.breed_clubs bc
  where ss.show_id = p_show_id
    and upper(trim(coalesce(ss.sanctioning_body, ''))) = 'NATIONAL CLUB'
    and lower(trim(coalesce(bc.breed_name, ''))) =
        lower(trim(coalesce(ss.breed_name, '')))
    and coalesce(trim(ss.club_name), '') = '';

  /*
   * Fill missing national breed-club sweepstakes email addresses.
   */
  update public.show_sanctions ss
  set sweepstakes_email = bcc.email
  from public.breed_clubs bc
  join public.breed_club_contacts bcc
    on bcc.breed_club_id = bc.id
  where ss.show_id = p_show_id
    and upper(trim(coalesce(ss.sanctioning_body, ''))) = 'NATIONAL CLUB'
    and lower(trim(coalesce(bc.breed_name, ''))) =
        lower(trim(coalesce(ss.breed_name, '')))
    and lower(trim(coalesce(bcc.contact_role, '')))
        like '%sweepstakes%'
    and bcc.contact_role is distinct from 'WSG Sweepstakes'
    and coalesce(trim(bcc.email), '') <> ''
    and coalesce(trim(ss.sweepstakes_email), '') = '';

  /*
   * Attach sanction and section information to existing artifacts.
   */
  perform public.sync_club_report_artifact_metadata(
    p_show_id,
    null
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.sync_show_sanction_from_master()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  v_club_id uuid;
  v_club_name text;
  v_contact_email text;
begin
  -- ARBA always routes to ARBA sanctions email
  if upper(coalesce(new.sanctioning_body, '')) = 'ARBA' then
    select bc.id
      into v_club_id
    from public.breed_clubs bc
    where upper(coalesce(bc.sanctioning_body, '')) = 'ARBA'
      and upper(coalesce(bc.club_name, '')) = 'ARBA'
    limit 1;

    new.breed_club_id := v_club_id;
    new.club_name := 'ARBA';
    new.sweepstakes_email := 'sanctions@arba.net';
    return new;
  end if;

  -- If no linked club yet, try to find one by sanctioning body + breed name
  if new.breed_club_id is null
     and coalesce(new.breed_name, '') <> '' then
    select bc.id
      into v_club_id
    from public.breed_clubs bc
    where upper(coalesce(bc.sanctioning_body, '')) = upper(coalesce(new.sanctioning_body, ''))
      and lower(trim(coalesce(bc.breed_name, ''))) = lower(trim(coalesce(new.breed_name, '')))
      and coalesce(bc.is_active, true) = true
    order by bc.updated_at desc nulls last,
             bc.created_at desc nulls last,
             bc.id
    limit 1;

    if v_club_id is not null then
      new.breed_club_id := v_club_id;
    end if;
  end if;

  -- If linked, copy current master values into show_sanctions
  if new.breed_club_id is not null then
    select
      bc.club_name,
      bcc.email
    into
      v_club_name,
      v_contact_email
    from public.breed_clubs bc
    left join lateral (
      select c.email
      from public.breed_club_contacts c
      where c.breed_club_id = bc.id
        and coalesce(c.is_active, true) = true
        and c.contact_role is distinct from 'WSG Sweepstakes'
      order by coalesce(c.is_primary, false) desc,
               c.updated_at desc nulls last,
               c.created_at desc nulls last,
               c.id
      limit 1
    ) bcc on true
    where bc.id = new.breed_club_id;

    new.club_name := v_club_name;
    new.sweepstakes_email := v_contact_email;
  end if;

  return new;
end;
$function$;

-- NARBC has separate breed records. Keep one WSG contact in the shared
-- directory and leave the breed report contacts primary on their records.
with directory_club as (
  select id from public.breed_clubs
  where upper(btrim(club_name)) = 'NATIONAL ANGORA RBC, INC'
    and lower(btrim(breed_name)) = 'english angora'
    and lower(btrim(club_type)) = 'national breed clubs'
    and is_active
  order by id limit 1
)
insert into public.breed_club_contacts (
  breed_club_id, contact_name, contact_role, email, is_primary, is_active
)
select id, 'Angel Semerling', 'WSG Sweepstakes',
  'hairybunsrabbitry@gmail.com', false, true
from directory_club c
where not exists (
  select 1 from public.breed_club_contacts x
  where x.breed_club_id = c.id and x.contact_role = 'WSG Sweepstakes'
);

create function show_addons_private.wsg_directory_email()
returns text language sql stable set search_path = '' as $$
  select nullif(btrim(x.email), '')
  from public.breed_club_contacts x
  join public.breed_clubs c on c.id = x.breed_club_id
  where upper(btrim(c.club_name)) = 'NATIONAL ANGORA RBC, INC'
    and lower(btrim(c.breed_name)) = 'english angora'
    and lower(btrim(c.club_type)) = 'national breed clubs'
    and c.is_active and x.is_active and x.contact_role = 'WSG Sweepstakes'
    and length(btrim(x.email)) <= 254
    and btrim(x.email) ~ '^[^[:space:]@,;<>]+@[^[:space:]@,;<>]+[.][^[:space:]@,;<>]+$'
  order by x.updated_at desc nulls last, x.id
  limit 1;
$$;

-- Existing bucket-wide policies allow general show-files access. The WSG
-- archive is read and written by the Edge Function after contest checks.
create policy wsg_host_report_archive_guard on storage.objects as restrictive
for all to anon, authenticated
using (bucket_id <> 'show-files' or name !~ '^wsg-host-reports(/|$)')
with check (bucket_id <> 'show-files' or name !~ '^wsg-host-reports(/|$)');

create table show_addons_private.wsg_host_reports (
  offering_id uuid primary key references show_addons_private.offerings(id) on delete cascade,
  sanction_status text not null default 'unsanctioned'
    check (sanction_status in ('unsanctioned', 'requested', 'sanctioned')),
  due_date date,
  recipient_email text,
  auto_send boolean not null default false,
  sent_at timestamptz,
  sent_by uuid references auth.users(id) on delete set null,
  provider_message_id text,
  sent_archive_path text,
  delivery_id uuid,
  delivery_recipient_email text,
  delivery_started_at timestamptz,
  lease_until timestamptz,
  delivery_payload jsonb,
  check (not auto_send or sanction_status = 'sanctioned')
);
alter table show_addons_private.wsg_host_reports enable row level security;
revoke all on show_addons_private.wsg_host_reports from public, anon, authenticated;

create function show_addons_private.is_wsg(p show_addons_private.offerings)
returns boolean language sql stable set search_path = '' as $$
  select p.kind = 'contest' and p.contest_config->>'report_format' = 'narbc_wsg';
$$;

create function show_addons_private.wsg_report_list(p_show uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(public.user_can_manage_show_contests(p_show), false) then
    raise exception 'Contest management permission is required.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'offering_id', o.id, 'name', o.name, 'published_at', o.results_published_at,
      'sanction_status', coalesce(r.sanction_status, 'unsanctioned'),
      'due_date', coalesce(r.due_date, coalesce(s.end_date, s.start_date)::date + 30),
      'recipient_email', coalesce(r.recipient_email, directory.email),
      'recipient_override', r.recipient_email, 'directory_email', directory.email,
      'auto_send', coalesce(r.auto_send, false),
      'sent_at', r.sent_at, 'sent_copy_available', r.sent_archive_path is not null,
      'delivery_pending', r.delivery_id is not null
    ) order by o.name, o.id)
    from show_addons_private.offerings o join public.shows s on s.id = o.show_id
    left join show_addons_private.wsg_host_reports r on r.offering_id = o.id
    cross join (select show_addons_private.wsg_directory_email() as email) directory
    where o.show_id = p_show and show_addons_private.is_wsg(o)
  ), '[]'::jsonb);
end;
$$;

create function show_addons_private.update_wsg_report(
  p_offering uuid, p_status text, p_due_date date, p_email text, p_auto_send boolean,
  p_record_sent boolean
) returns void language plpgsql security definer set search_path = '' as $$
declare
  o show_addons_private.offerings%rowtype;
  r show_addons_private.wsg_host_reports%rowtype;
  email text := nullif(btrim(p_email), '');
  recipient text := coalesce(email, show_addons_private.wsg_directory_email());
begin
  select * into o from show_addons_private.offerings where id = p_offering for update;
  if not coalesce(show_addons_private.is_wsg(o), false)
    or not coalesce(public.user_can_manage_show_contests(o.show_id), false) then
    raise exception 'Contest management permission is required.' using errcode = '42501';
  end if;
  insert into show_addons_private.wsg_host_reports(offering_id) values (o.id)
    on conflict do nothing;
  select * into r from show_addons_private.wsg_host_reports where offering_id = o.id for update;
  if p_record_sent then
    if r.sanction_status <> 'sanctioned' then
      raise exception 'Confirm the sanction before recording delivery.';
    end if;
    if r.lease_until > now() then
      raise exception 'An automatic delivery is in progress.';
    end if;
    update show_addons_private.wsg_host_reports
      set sent_at = now(), sent_by = auth.uid(), lease_until = null,
        delivery_id = null, delivery_recipient_email = null,
        delivery_started_at = null, delivery_payload = null
      where offering_id = o.id and sent_at is null;
    return;
  end if;
  if p_status is null or p_status not in ('unsanctioned', 'requested', 'sanctioned')
    or (email is not null and (length(email) > 254 or email !~ '^[^[:space:]@,;<>]+@[^[:space:]@,;<>]+[.][^[:space:]@,;<>]+$'))
    or (p_auto_send and (p_status <> 'sanctioned' or recipient is null)) then
    raise exception 'Automatic delivery requires an approved sanction and a valid recipient email.';
  end if;
  if r.delivery_id is not null and (p_status, email) is distinct from (r.sanction_status, r.recipient_email) then
    raise exception 'Resolve the pending automatic delivery before changing its sanction or recipient.';
  end if;
  update show_addons_private.wsg_host_reports
    set sanction_status = p_status, due_date = p_due_date, recipient_email = email,
      auto_send = coalesce(p_auto_send, false)
    where offering_id = o.id;
end;
$$;

-- The same snapshot supplies the download and the email attachment.
create function show_addons_private.wsg_report_snapshot(p_offering uuid)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'show_id', s.id, 'offering_id', o.id,
    'show_name', s.name, 'contest_name', o.name, 'host_club', s.club_name,
    'location', s.location_name, 'start_date', s.start_date,
    'end_date', coalesce(s.end_date, s.start_date), 'published_at', o.results_published_at,
    'sanction_status', coalesce(r.sanction_status, 'unsanctioned'),
    'due_date', coalesce(r.due_date, coalesce(s.end_date, s.start_date)::date + 30),
    'configured_classes', coalesce(o.contest_config->'categories', '[]'::jsonb),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'class', x.registration_data->>'category',
        'exhibitor', coalesce(nullif(e.showing_name, ''), e.display_name),
        'exhibitor_number', e.exhibitor_number,
        'status', coalesce(ops.result->>'status', 'pending'),
        'place', ops.result->'place', 'awards', coalesce(ops.result->'awards', '[]'::jsonb)
      ) order by x.id)
      from show_addons_private.selections x
      join public.entry_carts c on c.id = x.cart_id and c.status = 'submitted'
      join public.exhibitors e on e.id = x.exhibitor_id
      left join show_addons_private.contest_operations ops on ops.selection_id = x.id
      where x.offering_id = o.id
        and coalesce(ops.approval_status,
          case when x.config_snapshot->>'requires_approval' = 'true' then 'pending' else 'accepted' end) = 'accepted'
        and coalesce(ops.result->>'status', 'pending') not in ('absent', 'withdrawn')
    ), '[]'::jsonb)
  )
  from show_addons_private.offerings o join public.shows s on s.id = o.show_id
  left join show_addons_private.wsg_host_reports r on r.offering_id = o.id
  where o.id = p_offering and show_addons_private.is_wsg(o);
$$;

create function show_addons_private.get_wsg_snapshot(p_offering uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from show_addons_private.offerings o
    where o.id = p_offering and show_addons_private.is_wsg(o)
      and public.user_can_manage_show_contests(o.show_id)
  ) then
    raise exception 'Contest management permission is required.' using errcode = '42501';
  end if;
  return show_addons_private.wsg_report_snapshot(p_offering)
    || jsonb_build_object('sent_archive_path', (
      select r.sent_archive_path from show_addons_private.wsg_host_reports r
      where r.offering_id = p_offering
    ));
end;
$$;

-- The checked Edge Function owns the email claim. Retried provider requests
-- use the same payload and key within the provider's idempotency window.
create function show_addons_private.claim_wsg_delivery(
  p_show uuid, p_offering uuid, p_email text, p_published_at timestamptz
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  o show_addons_private.offerings%rowtype;
  r show_addons_private.wsg_host_reports%rowtype;
  recipient text;
begin
  select * into o from show_addons_private.offerings where id = p_offering and show_id = p_show for update;
  if not coalesce(show_addons_private.is_wsg(o), false) then return null; end if;
  select * into r from show_addons_private.wsg_host_reports where offering_id = o.id for update;
  recipient := coalesce(r.recipient_email, show_addons_private.wsg_directory_email());
  if r.sent_at is not null or not coalesce(r.auto_send, false)
    or r.sanction_status <> 'sanctioned' or recipient is null
    or o.results_published_at is null then return null; end if;
  if (recipient, o.results_published_at) is distinct from (p_email, p_published_at) then
    raise exception 'The WSG recipient or published results changed. Review the send again.';
  end if;
  if r.lease_until > now() then
    raise exception 'A WSG delivery is already in progress.';
  end if;
  if r.delivery_id is not null and
    (r.delivery_started_at < now() - interval '23 hours'
     or r.delivery_recipient_email is distinct from recipient
     or r.delivery_payload->>'published_at' is distinct from to_jsonb(o.results_published_at)#>>'{}') then
    raise exception 'Verify the earlier delivery before sending this WSG report again.';
  end if;
  update show_addons_private.wsg_host_reports
    set delivery_id = coalesce(r.delivery_id, gen_random_uuid()),
      delivery_recipient_email = recipient,
      delivery_started_at = coalesce(r.delivery_started_at, now()),
      lease_until = now() + interval '2 minutes',
      delivery_payload = coalesce(r.delivery_payload, show_addons_private.wsg_report_snapshot(o.id))
    where offering_id = o.id returning * into r;
  return jsonb_build_object(
    'id', r.delivery_id, 'recipient', r.delivery_recipient_email, 'report', r.delivery_payload
  );
end;
$$;

create function show_addons_private.finish_wsg_delivery(
  p_offering uuid, p_delivery uuid, p_actor uuid, p_message_id text, p_rejected boolean,
  p_archive_path text
) returns void language plpgsql security definer set search_path = '' as $$
begin
  update show_addons_private.wsg_host_reports
    set lease_until = null,
      sent_at = case when p_message_id is not null then now() else sent_at end,
      sent_by = case when p_message_id is not null then p_actor else sent_by end,
      provider_message_id = coalesce(p_message_id, provider_message_id),
      sent_archive_path = case when p_message_id is not null then p_archive_path else sent_archive_path end,
      delivery_id = case when p_rejected or p_message_id is not null then null else delivery_id end,
      delivery_recipient_email = case when p_rejected or p_message_id is not null then null else delivery_recipient_email end,
      delivery_started_at = case when p_rejected or p_message_id is not null then null else delivery_started_at end,
      delivery_payload = case when p_rejected or p_message_id is not null then null else delivery_payload end
    where offering_id = p_offering and delivery_id = p_delivery and sent_at is null
      and (p_message_id is null or p_archive_path ~
        ('^wsg-host-reports/' || (delivery_payload->>'show_id') || '/' ||
         offering_id::text || '/[a-z0-9-]+[.]pdf$'));
  if not found then raise exception 'The WSG delivery claim or archive is unavailable.'; end if;
end;
$$;

create function public.get_wsg_host_reports(p_show uuid) returns jsonb
language sql security invoker set search_path = '' as $$
  select show_addons_private.wsg_report_list(p_show);
$$;

create function public.update_wsg_host_report(
  p_offering uuid, p_status text default null, p_due_date date default null,
  p_email text default null, p_auto_send boolean default false, p_record_sent boolean default false
) returns void language sql security invoker set search_path = '' as $$
  select show_addons_private.update_wsg_report(p_offering, p_status, p_due_date, p_email, p_auto_send, p_record_sent);
$$;

create function public.get_wsg_host_report(p_offering uuid) returns jsonb
language sql security invoker set search_path = '' as $$
  select show_addons_private.get_wsg_snapshot(p_offering);
$$;

create function public.claim_wsg_host_delivery(
  p_show uuid, p_offering uuid, p_email text, p_published_at timestamptz
) returns jsonb
language sql security invoker set search_path = '' as $$
  select show_addons_private.claim_wsg_delivery(p_show, p_offering, p_email, p_published_at);
$$;

create function public.finish_wsg_host_delivery(
  p_offering uuid, p_delivery uuid, p_actor uuid, p_message_id text, p_rejected boolean,
  p_archive_path text default null
) returns void language sql security invoker set search_path = '' as $$
  select show_addons_private.finish_wsg_delivery(p_offering, p_delivery, p_actor, p_message_id, p_rejected, p_archive_path);
$$;

revoke all on function show_addons_private.is_wsg(show_addons_private.offerings),
  show_addons_private.wsg_report_snapshot(uuid), show_addons_private.wsg_directory_email()
  from public, anon, authenticated, service_role;
revoke all on function show_addons_private.wsg_report_list(uuid),
  show_addons_private.update_wsg_report(uuid,text,date,text,boolean,boolean),
  show_addons_private.get_wsg_snapshot(uuid), public.get_wsg_host_reports(uuid),
  public.update_wsg_host_report(uuid,text,date,text,boolean,boolean), public.get_wsg_host_report(uuid)
  from public, anon;
grant execute on function show_addons_private.wsg_report_list(uuid),
  show_addons_private.update_wsg_report(uuid,text,date,text,boolean,boolean),
  show_addons_private.get_wsg_snapshot(uuid), public.get_wsg_host_reports(uuid),
  public.update_wsg_host_report(uuid,text,date,text,boolean,boolean), public.get_wsg_host_report(uuid)
  to authenticated;
revoke all on function show_addons_private.claim_wsg_delivery(uuid,uuid,text,timestamptz),
  show_addons_private.finish_wsg_delivery(uuid,uuid,uuid,text,boolean,text),
  public.claim_wsg_host_delivery(uuid,uuid,text,timestamptz), public.finish_wsg_host_delivery(uuid,uuid,uuid,text,boolean,text)
  from public, anon, authenticated;
grant execute on function show_addons_private.claim_wsg_delivery(uuid,uuid,text,timestamptz),
  show_addons_private.finish_wsg_delivery(uuid,uuid,uuid,text,boolean,text),
  public.claim_wsg_host_delivery(uuid,uuid,text,timestamptz), public.finish_wsg_host_delivery(uuid,uuid,uuid,text,boolean,text)
  to service_role;
notify pgrst, 'reload schema';
