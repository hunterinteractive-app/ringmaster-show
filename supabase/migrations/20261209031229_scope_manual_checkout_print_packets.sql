-- Staff can prepare a checkout packet from Print/mail without changing access
-- to the existing full exhibitor export. Cache each audience and sheet option separately.
alter table public.exhibitor_print_packs
  add column include_all_exhibitors boolean not null default false,
  add column checkout_sheet jsonb,
  add constraint checkout_print_packet_family
    check ((not include_all_exhibitors and checkout_sheet is null)
      or (manual_delivery and report_family = 'results'));

drop index public.one_current_manual_print_pack;
create unique index one_current_manual_print_pack on public.exhibitor_print_packs (
  show_id, coalesce(section_id, '00000000-0000-0000-0000-000000000000'::uuid),
  report_family, include_all_exhibitors, (checkout_sheet is not null)
) where is_current and manual_delivery;

alter policy print_pack_select on public.exhibitor_print_packs using (
  (not manual_delivery and public.can_access_exhibitor_print_pack(show_id))
  or (manual_delivery and public.user_can_email_reports(show_id)
    and (not include_all_exhibitors or public.can_access_exhibitor_print_pack(show_id)))
);

-- Use the existing manifest ordering and source checks for both audiences.
create function report_delivery_private.sources(
  p_show_id uuid, p_section_id uuid, p_family text,
  p_include_all_exhibitors boolean, p_include_checkout_sheet boolean default false
) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_agg(jsonb_build_object('id', a.id, 'generation', a.generation,
    'storage_bucket', a.storage_bucket, 'storage_path', a.storage_path, 'sha256', a.file_hash_sha256,
    'artifact_status', a.artifact_status, 'report_name', a.report_name, 'exhibitor_id', e.id,
    'label', concat_ws(' - ', coalesce(nullif(e.showing_name, ''), e.display_name, e.first_name || ' ' || e.last_name), a.report_name))
    || case when p_include_checkout_sheet then jsonb_build_object('exhibitor_name',
      coalesce(nullif(trim(e.showing_name), ''), nullif(trim(e.display_name), ''),
        nullif(trim(concat_ws(' ', e.first_name, e.last_name)), ''), 'Exhibitor'))
      else '{}'::jsonb end
    order by lower(coalesce(e.last_name, e.showing_name, e.display_name, '')),
      case when p_include_all_exhibitors then lower(coalesce(e.first_name, '')) end, e.id,
      case when a.report_name = 'legs' then 1 else 0 end, a.scope_key, a.id)
  from public.show_report_artifacts a join public.exhibitors e on e.id::text = a.metadata->>'exhibitor_id'
  where a.show_id = p_show_id and a.is_current
    and (p_include_all_exhibitors or nullif(trim(e.email), '') is null)
    and (p_section_id is null or p_section_id = any(a.section_ids) or a.metadata->>'section_id' = p_section_id::text)
    and ((p_family = 'results' and a.report_name in ('exhibitor_report', 'legs'))
      or (p_family = 'checkin' and a.report_name = 'checkin_sheet'));
$$;
revoke all on function report_delivery_private.sources(uuid,uuid,text,boolean,boolean)
  from public, anon, authenticated;
grant execute on function report_delivery_private.sources(uuid,uuid,text,boolean,boolean) to service_role;

create or replace function report_delivery_private.sources(p_show_id uuid,p_section_id uuid,p_family text)
returns jsonb language sql stable set search_path = '' as $$
  select report_delivery_private.sources(p_show_id, p_section_id, p_family, false);
$$;

create function report_delivery_private.queue_pack(
  p_show_id uuid, p_section_id uuid, p_family text, p_include_all_exhibitors boolean,
  p_include_checkout_sheet boolean default false
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_sources jsonb;
  v_checkout_sheet jsonb;
begin
  if auth.uid() is null or not coalesce(public.user_can_email_reports(p_show_id), false) then
    raise exception 'Show staff access required.' using errcode = '42501';
  end if;
  if p_include_all_exhibitors and not coalesce(public.can_access_exhibitor_print_pack(p_show_id), false) then
    raise exception 'The full exhibitor packet is restricted to selected accounts.' using errcode = '42501';
  end if;
  if p_family is null or p_family not in ('results', 'checkin')
    or p_include_all_exhibitors is null or p_include_checkout_sheet is null
    or ((p_include_all_exhibitors or p_include_checkout_sheet) and p_family <> 'results')
    or (p_section_id is not null and not exists (
      select 1 from public.show_sections where id = p_section_id and show_id = p_show_id
    )) then
    raise exception 'Invalid report scope.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('manual-print:' || p_show_id::text, 0));
  if p_include_all_exhibitors and exists (
    select 1 from public.show_report_artifacts a
    where a.show_id = p_show_id and a.is_current and a.report_name in ('exhibitor_report', 'legs')
      and (p_section_id is null or p_section_id = any(a.section_ids) or a.metadata->>'section_id' = p_section_id::text)
      and not exists (select 1 from public.exhibitors e where e.id::text = a.metadata->>'exhibitor_id')
  ) then
    raise exception 'Some exhibitor contacts could not be loaded. Refresh before printing.' using errcode = '22023';
  end if;
  v_sources := report_delivery_private.sources(
    p_show_id, p_section_id, p_family, p_include_all_exhibitors, p_include_checkout_sheet
  );
  if v_sources is null then
    raise exception '%',
      case when p_include_all_exhibitors then 'Generate the selected reports before preparing this packet.'
           else 'No no-email reports are available. Generate reports first.' end
      using errcode = '22023';
  end if;
  if exists (select 1 from jsonb_array_elements(v_sources) s
    where s->>'artifact_status' <> 'generated' or nullif(s->>'storage_path', '') is null) then
    raise exception 'Finish generating these reports before printing.' using errcode = '22023';
  end if;
  if p_include_checkout_sheet then
    select jsonb_build_object('show_name', s.name, 'section_name', case when sec.id is null then 'All shows'
      else coalesce(nullif(trim(sec.display_name), ''), initcap(sec.kind::text) || ' ' || upper(sec.letter)) end)
    into v_checkout_sheet
    from public.shows s
    left join public.show_sections sec on sec.id = p_section_id
    where s.id = p_show_id;
  end if;
  select id into v_id from public.exhibitor_print_packs
  where show_id = p_show_id and manual_delivery and section_id is not distinct from p_section_id
    and report_family = p_family and include_all_exhibitors = p_include_all_exhibitors
    and checkout_sheet is not distinct from v_checkout_sheet
    and is_current and sources = v_sources and artifact_status in ('queued', 'running', 'generated');
  if v_id is not null then return v_id; end if;

  update public.exhibitor_print_packs set is_current = false
  where show_id = p_show_id and manual_delivery and section_id is not distinct from p_section_id
    and report_family = p_family and include_all_exhibitors = p_include_all_exhibitors
    and (checkout_sheet is not null) = p_include_checkout_sheet and is_current;
  v_id := gen_random_uuid();
  insert into public.exhibitor_print_packs (
    id, show_id, requested_by, sources, storage_path, manual_delivery, section_id, report_family,
    include_all_exhibitors, checkout_sheet, file_name
  ) values (
    v_id, p_show_id, auth.uid(), v_sources, p_show_id::text || '/' || v_id::text || '/report.pdf',
    true, p_section_id, p_family, p_include_all_exhibitors, v_checkout_sheet,
    case when p_include_checkout_sheet then 'exhibitor-checkout-packet-with-sheet.pdf'
         when p_include_all_exhibitors then 'exhibitor-checkout-packet.pdf'
         else 'print-mail-' || p_family || '.pdf' end
  );
  return v_id;
end;
$$;
revoke all on function report_delivery_private.queue_pack(uuid,uuid,text,boolean,boolean) from public, anon;
grant execute on function report_delivery_private.queue_pack(uuid,uuid,text,boolean,boolean) to authenticated;

create or replace function report_delivery_private.queue_pack(p_show_id uuid,p_section_id uuid,p_family text)
returns uuid language sql set search_path = '' as $$
  select report_delivery_private.queue_pack(p_show_id, p_section_id, p_family, false);
$$;

create function public.queue_manual_report_print_pack(
  p_show_id uuid, p_section_id uuid, p_family text, p_include_all_exhibitors boolean
) returns uuid language sql set search_path = '' as $$
  select report_delivery_private.queue_pack(p_show_id, p_section_id, p_family, p_include_all_exhibitors);
$$;
revoke all on function public.queue_manual_report_print_pack(uuid,uuid,text,boolean) from public, anon;
grant execute on function public.queue_manual_report_print_pack(uuid,uuid,text,boolean) to authenticated;

create function public.queue_manual_report_print_pack(
  p_show_id uuid, p_section_id uuid, p_family text, p_include_all_exhibitors boolean, p_include_checkout_sheet boolean
) returns uuid language sql set search_path = '' as $$
  select report_delivery_private.queue_pack(
    p_show_id, p_section_id, p_family, p_include_all_exhibitors, p_include_checkout_sheet
  );
$$;
revoke all on function public.queue_manual_report_print_pack(uuid,uuid,text,boolean,boolean) from public, anon;
grant execute on function public.queue_manual_report_print_pack(uuid,uuid,text,boolean,boolean) to authenticated;

-- The existing merge worker uses the same RPC and checks access again after
-- reading the source files. The full packet also rechecks the allowlist.
create or replace function public.manual_print_pack_current_sources(p_pack_id uuid)
returns jsonb language plpgsql set search_path = '' as $$
declare p public.exhibitor_print_packs;
begin
  select * into p from public.exhibitor_print_packs where id = p_pack_id and manual_delivery and is_current;
  if p.id is null or not coalesce(public.user_can_email_reports(p.show_id, p.requested_by), false)
    or (p.include_all_exhibitors and not exists (
      select 1 from public.exhibitor_print_pack_accounts where user_id = p.requested_by
    )) then
    raise exception 'Print pack access was revoked.' using errcode = '42501';
  end if;
  return coalesce(report_delivery_private.sources(
    p.show_id, p.section_id, p.report_family, p.include_all_exhibitors, p.checkout_sheet is not null
  ), '[]'::jsonb);
end;
$$;

notify pgrst, 'reload schema';
