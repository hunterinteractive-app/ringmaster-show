-- Keep checkout compatible with saved registrations by applying new requirements on save.
CREATE OR REPLACE FUNCTION show_addons_private.save_registration(p_cart_id uuid, p_offering_id uuid, p_exhibitor_id uuid, p_quantity integer, p_answers jsonb, p_division text, p_animal_key text, p_data jsonb, p_id uuid, p_staff boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare c public.entry_carts%rowtype; o show_addons_private.offerings%rowtype; choices show_addons_private.offerings%rowtype;
  r show_addons_private.selections%rowtype; carrier uuid; section uuid; animal jsonb; fields jsonb; data jsonb; wsg_family text; v_registration_id uuid:=coalesce(p_id,extensions.gen_random_uuid());
begin
  if p_staff then
    select * into c from public.entry_carts where id=p_cart_id for update;
    perform show_addons_private.assert_contests(c.show_id);
    if c.status<>'active' or c.active_payment_session_id is not null then raise exception 'This cart is no longer editable.'; end if;
  else c:=show_addons_private.assert_cart(p_cart_id,true); end if;
  select * into o from show_addons_private.offerings where id=p_offering_id for update;
  if not found then raise exception 'Item not found.'; end if;
  if o.results_published_at is not null then raise exception 'Registration is closed because results have been published.'; end if;
  if p_staff then
    if o.kind<>'contest' or not coalesce((o.contest_config->>'allow_walkup')::boolean,false) then raise exception 'Enable walk-up registrations in this contest’s settings first.'; end if;
    if o.show_id<>c.show_id or not exists(select 1 from public.exhibitors e where e.id=p_exhibitor_id and e.owner_user_id=c.user_id and e.is_active) then raise exception 'Invalid exhibitor or contest.'; end if;
    choices:=o; choices.use_show_entry_dates:=false; choices.registration_open_at:=null; choices.registration_close_at:=null;
    perform show_addons_private.assert_eligible(c,choices,p_exhibitor_id);
  else perform show_addons_private.assert_eligible(c,o,p_exhibitor_id); end if;
  select * into r from show_addons_private.selections where selections.id=v_registration_id;
  if found and (r.cart_id<>c.id or r.offering_id<>o.id or r.exhibitor_id<>p_exhibitor_id) then raise exception 'This registration belongs to a different cart or exhibitor.' using errcode='42501'; end if;
  p_division:=nullif(btrim(p_division),''); p_animal_key:=nullif(btrim(p_animal_key),'');
  choices:=o;
  if jsonb_array_length(coalesce(o.contest_config->'animal_sources','[]'))>0 or jsonb_array_length(coalesce(o.contest_config->'animal_roles','[]'))>0 then
    choices.animal_selection:='none'; p_animal_key:=null;
  end if;
  animal:=show_addons_private.validate_choices(c,choices,p_exhibitor_id,p_division,p_animal_key);
  data:=show_addons_private.registration_data(c,o,p_exhibitor_id,p_data,p_division);
  fields:=show_addons_private.effective_fields(o.fields,data,p_division);
  if o.contest_config->>'report_format' = 'narbc_wsg' then
    wsg_family := show_addons_private.wsg_class_family(data->>'category');
    if wsg_family in ('skein', 'michiganInBloom') then
      if not (data ? 'project_title') then
        raise exception 'Enter %.', case when wsg_family = 'skein'
          then 'Intended end use' else 'Entry title/description' end;
      end if;
      if jsonb_typeof(data->'wsg_display_allowed') is distinct from 'boolean' then
        raise exception 'Choose Yes or No for display permission.';
      end if;
      p_answers := coalesce(p_answers, '{}'::jsonb);
      select coalesce(jsonb_agg(
        field.value || jsonb_build_object('required',
          wsg_family = 'skein' or field.value->>'id' <> 'wsg_other_fiber')
        order by field.position), '[]'::jsonb)
      into fields
      from jsonb_array_elements(fields) with ordinality as field(value, position);
    elsif wsg_family = 'wool' then
      data := data - 'project_title';
    end if;
  end if;
  perform show_addons_private.validate_registration_limits(c,o,p_exhibitor_id,p_quantity,data,v_registration_id);
  perform show_addons_private.validate_fields(fields,p_answers);
  perform show_addons_private.validate_uploads(o.id,c.user_id,fields,p_answers);
  if not p_staff and nullif(o.contest_config->>'submission_close_at','') is not null and (o.contest_config->>'submission_close_at')::timestamptz<now() then raise exception 'The submission deadline has passed.'; end if;
  if r.id is not null then carrier:=r.carrier_id;
  else
    select sections.id into section from public.show_sections sections where show_id=c.show_id order by sort_order,sections.id limit 1;
    if section is null then raise exception 'The secretary must set up at least one show section before accepting registrations.'; end if;
    insert into public.entry_cart_items(cart_id,section_id,exhibitor_id,species,tattoo,is_checkin_fee_carrier,is_show_addon_carrier)
      values(c.id,section,p_exhibitor_id,'rabbit','SHOW-ADDON',true,true) returning entry_cart_items.id into carrier;
  end if;
  insert into show_addons_private.selections(id,offering_id,show_id,cart_id,exhibitor_id,carrier_id,quantity,unit_price_cents,name,kind,fields,answers,division,animal_key,animal_snapshot,registration_data,config_snapshot)
    values(v_registration_id,o.id,o.show_id,c.id,p_exhibitor_id,carrier,p_quantity,o.price_cents,o.name,o.kind,fields,p_answers,p_division,p_animal_key,animal,data,o.contest_config)
    on conflict on constraint selections_pkey do update set quantity=excluded.quantity,unit_price_cents=excluded.unit_price_cents,
      name=excluded.name,fields=excluded.fields,answers=excluded.answers,division=excluded.division,animal_key=excluded.animal_key,
      animal_snapshot=excluded.animal_snapshot,registration_data=excluded.registration_data,config_snapshot=excluded.config_snapshot,updated_at=now();
  delete from show_addons_private.contest_drafts where contest_drafts.id=v_registration_id and cart_id=c.id;
  perform show_addons_private.refresh_cart(c.id);
  return v_registration_id;
end; $function$;
