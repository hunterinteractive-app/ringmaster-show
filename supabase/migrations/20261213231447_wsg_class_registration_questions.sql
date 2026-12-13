create or replace function show_addons_private.wsg_class_family(p_class text)
returns text language sql immutable set search_path = '' as $$
  select case
    when nullif(btrim(p_class), '') is null then null
    when lower(btrim(p_class)) = 'michigan in bloom' then 'michiganInBloom'
    when lower(btrim(p_class)) like 'wool %' then 'wool'
    when lower(btrim(p_class)) like 'garment %' then 'garment'
    when lower(btrim(p_class)) like 'processed fiber %' then 'processedFiber'
    else 'skein'
  end;
$$;

revoke all on function show_addons_private.wsg_class_family(text) from public, anon;
grant execute on function show_addons_private.wsg_class_family(text) to authenticated, service_role;

create or replace function show_addons_private.effective_fields(
  p_fields jsonb, p_data jsonb, p_division text
)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(jsonb_agg(value order by position), '[]')
  from jsonb_array_elements(p_fields) with ordinality as field(value, position)
  where (coalesce(value->>'only_category', '') = '' or value->>'only_category' = p_data->>'category')
    and (coalesce(value->>'only_division', '') = '' or value->>'only_division' = p_division)
    and (value->'wsg_garment_only' is distinct from 'true'::jsonb
      or show_addons_private.wsg_class_family(p_data->>'category') = 'garment')
    and (coalesce(value->'wsg_class_families', '[]') = '[]'::jsonb
      or value->'wsg_class_families' ? show_addons_private.wsg_class_family(p_data->>'category'));
$$;

CREATE OR REPLACE FUNCTION show_addons_private.registration_data(p_cart public.entry_carts, p_offer show_addons_private.offerings, p_ex uuid, p_data jsonb, p_division text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare cfg jsonb:=p_offer.contest_config; d jsonb:=coalesce(p_data,'{}'); r jsonb; member jsonb; ages integer[]:='{}';
  n integer; active_count integer:=0; alternates integer:=0; cutoff date; birthday date; chosen_age integer;
  animals jsonb:='[]'; a jsonb; snapshot jsonb; keys text[]:='{}'; rules jsonb;
begin
  if jsonb_typeof(d)<>'object' or length(d::text)>60000 then raise exception 'Invalid registration details.'; end if;
  if p_offer.kind<>'contest' then
    if d<>'{}'::jsonb then raise exception 'Registration details are only used for contests.'; end if;
    return d;
  end if;
  if jsonb_array_length(coalesce(cfg->'categories','[]'))>0 then
    if not(cfg->'categories' ? coalesce(d->>'category','')) then raise exception 'Choose a contest category.'; end if;
  elsif nullif(d->>'category','') is not null then raise exception 'This contest does not use categories.'; end if;
  if jsonb_array_length(coalesce(cfg->'sessions','[]'))>0 then
    select value into r from jsonb_array_elements(cfg->'sessions') where value->>'id'=d->>'session_id';
    if r is null then raise exception 'Choose a contest session.'; end if;
    d:=d||jsonb_build_object('session_name',r->>'name');
  elsif nullif(d->>'session_id','') is not null then raise exception 'This contest does not use sessions.'; end if;
  if cfg->>'report_format' = 'narbc_wsg' then
    if show_addons_private.wsg_class_family(d->>'category') in ('wool', 'skein', 'processedFiber', 'michiganInBloom') then
      if nullif(btrim(d->>'project_title'), '') is null then
        d := d - 'project_title';
      elsif jsonb_typeof(d->'project_title') <> 'string' or length(btrim(d->>'project_title')) > 200 then
        raise exception '% must be 200 characters or fewer.',
          case when show_addons_private.wsg_class_family(d->>'category') = 'michiganInBloom'
            then 'Entry title/description' else 'Intended end use' end;
      end if;
    else
      d := d - 'project_title';
    end if;
    if show_addons_private.wsg_class_family(d->>'category') = 'processedFiber' then
      d := d - 'wsg_display_allowed';
    end if;
  elsif cfg->>'entry_type'='project' and length(btrim(coalesce(d->>'project_title',''))) not between 1 and 200 then
    raise exception 'Enter a project title.';
  end if;
  select case coalesce(cfg->>'age_as_of','show_start') when 'custom' then (cfg->>'age_date')::date
    when 'show_end' then s.end_date else s.start_date end into cutoff from public.shows s where s.id=p_offer.show_id;
  if cfg->>'entry_type'='team' then
    if length(btrim(coalesce(d#>>'{team,name}',''))) not between 1 and 120
      or jsonb_typeof(d#>'{team,members}') is distinct from 'array' or jsonb_array_length(d#>'{team,members}')>30
      or d#>'{team,authorized}' is distinct from 'true'::jsonb then raise exception 'Enter the team name, roster, and coordinator authorization.'; end if;
    for member in select value from jsonb_array_elements(d#>'{team,members}') loop
      if length(btrim(coalesce(member->>'name',''))) not between 1 and 120 or coalesce(member->>'birthdate','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
        or to_char((member->>'birthdate')::date,'YYYY-MM-DD')<>member->>'birthdate' then raise exception 'Each team member needs a name and valid birthdate.'; end if;
      birthday:=(member->>'birthdate')::date;
      if birthday>current_date or birthday<current_date-interval '120 years' then raise exception 'Check the team member birthdate.'; end if;
      if lower(btrim(member->>'name'))||'|'||birthday::text=any(keys) then raise exception 'A member can appear only once on a team.'; end if;
      keys:=array_append(keys,lower(btrim(member->>'name'))||'|'||birthday::text);
      ages:=array_append(ages,extract(year from age(cutoff,birthday))::integer);
      if coalesce((member->>'alternate')::boolean,false) then alternates:=alternates+1; else active_count:=active_count+1; end if;
      if nullif(cfg->>'prerequisite_contest_id','') is not null and not coalesce((member->>'alternate')::boolean,false) and not exists(
        select 1 from show_addons_private.selections x join public.entry_carts c on c.id=x.cart_id join public.exhibitors e on e.id=x.exhibitor_id
        where x.offering_id=(cfg->>'prerequisite_contest_id')::uuid and x.show_id=p_offer.show_id
          and e.exhibitor_number::text=member->>'exhibitor_number' and (c.status='submitted' or c.id=p_cart.id)) then
        raise exception 'Each team member must have an exhibitor number and the required individual contest registration.';
      end if;
    end loop;
    if active_count<coalesce((cfg->>'team_min')::integer,3) or active_count>coalesce((cfg->>'team_max')::integer,4)
      or alternates>coalesce((cfg->>'team_alternates')::integer,0) then raise exception 'The roster does not meet the contest team size.'; end if;
  elsif coalesce((cfg->>'collect_birthdate')::boolean,false) or jsonb_array_length(coalesce(cfg->'age_rules','[]'))>0 then
    if coalesce(d->>'birthdate','')!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or to_char((d->>'birthdate')::date,'YYYY-MM-DD')<>d->>'birthdate'
      or (d->>'birthdate')::date>current_date or (d->>'birthdate')::date<current_date-interval '120 years' then raise exception 'Enter a valid contestant birthdate.'; end if;
    ages:=array[extract(year from age(cutoff,(d->>'birthdate')::date))::integer];
  end if;
  select value into rules from jsonb_array_elements(coalesce(cfg->'age_rules','[]')) where value->>'division'=p_division;
  if rules is not null then
    if cfg->>'entry_type'='team' and coalesce(cfg->>'team_age_rule','oldest')='oldest' then
      select max(v) into chosen_age from unnest(ages) v; ages:=array[chosen_age];
    end if;
    foreach n in array ages loop
      if n<(rules->>'min')::integer or n>(rules->>'max')::integer then raise exception 'The selected division does not match the age requirements.'; end if;
    end loop;
    d:=d||jsonb_build_object('age_cutoff',cutoff);
  end if;
  if jsonb_array_length(coalesce(cfg->'animal_sources','[]'))>0 or jsonb_array_length(coalesce(cfg->'animal_roles','[]'))>0 then
    if jsonb_typeof(coalesce(d->'animals','[]'))<>'array' or jsonb_array_length(coalesce(d->'animals','[]'))>10 then raise exception 'Invalid animal choices.'; end if;
    if p_offer.animal_selection='required' and jsonb_array_length(coalesce(d->'animals','[]'))<>greatest(jsonb_array_length(coalesce(cfg->'animal_roles','[]')),1) then raise exception 'Complete each animal choice.'; end if;
    keys:='{}';
    for a in select value from jsonb_array_elements(coalesce(d->'animals','[]')) loop
      if not(coalesce(nullif(cfg->'animal_sources','[]'::jsonb),'["entered"]') ? coalesce(a->>'source','')) then raise exception 'Choose an allowed animal source.'; end if;
      if jsonb_array_length(coalesce(cfg->'animal_roles','[]'))>0 and not(cfg->'animal_roles' ? coalesce(a->>'role','')) then raise exception 'Choose an animal for each role.'; end if;
      if coalesce(a->>'role','Animal')=any(keys) then raise exception 'Choose one animal per role.'; end if;
      keys:=array_append(keys,coalesce(a->>'role','Animal'));
      if a->>'source'='entered' then
        select value into snapshot from jsonb_array_elements(show_addons_private.offering_animals(p_cart,p_ex,p_offer.id)) where value->>'key'=a->>'key';
        if snapshot is null then raise exception 'Choose an eligible entered animal.'; end if;
        a:=snapshot||jsonb_build_object('source','entered','role',a->>'role');
      elsif a->>'source'='own' then
        if coalesce(a->>'species','') not in ('rabbit','cavy') or length(btrim(coalesce(a->>'label',''))) not between 1 and 250 then raise exception 'Describe the animal you will bring.'; end if;
      else a:=jsonb_build_object('source','provided','role',a->>'role','label','Organizer-provided animal'); end if;
      animals:=animals||jsonb_build_array(a);
    end loop;
    d:=d||jsonb_build_object('animals',animals);
  end if;
  return d;
end; $function$;

-- Update the offered form and keep saved answer IDs and registration snapshots.
with bloom_fields as (
  select value, position
  from jsonb_array_elements('[
    {"id":"wsg_fiber_discipline","label":"Fiber Discipline","type":"text","required":false,"wsg_class_families":["michiganInBloom"]},
    {"id":"wsg_artists_statement","label":"Artist''s Statement (no names)","type":"long_text","required":false,"wsg_class_families":["michiganInBloom"]},
    {"id":"wsg_other_fiber","label":"Other Fiber","type":"text","required":false,"wsg_class_families":["michiganInBloom"]},
    {"id":"wsg_also_entered_regular","label":"Also entered in regular WSG","type":"select","required":false,"options":["Yes","No"],"wsg_class_families":["michiganInBloom"]}
  ]'::jsonb) with ordinality as field(value, position)
), updated_offerings as (
  select offering.id,
    case
      when offering.contest_config->'categories' ? 'Michigan in Bloom' then offering.contest_config
      else jsonb_set(offering.contest_config, '{categories}',
        coalesce(offering.contest_config->'categories', '[]') || '["Michigan in Bloom"]'::jsonb)
    end as contest_config,
    (
      select coalesce(jsonb_agg(
        case when scopes.families is null then existing.value
          else existing.value || jsonb_build_object('wsg_class_families', scopes.families)
        end order by existing.position), '[]')
      from jsonb_array_elements(offering.fields) with ordinality as existing(value, position)
      cross join lateral (
        select case
          when existing.value->>'id' in ('wsg_yarn_weight', 'wsg_yards') then '["skein","garment"]'::jsonb
          when existing.value->>'id' in ('wsg_approx_wpi', 'wsg_techniques')
            or lower(btrim(existing.value->>'label')) in ('techniques used', 'pattern credit or construction notes')
            then '["skein"]'::jsonb
          when existing.value->>'id' = 'wsg_fiber_preparation'
            or lower(btrim(existing.value->>'label')) in ('how fiber was prepared', 'fiber preparation or spinning notes')
            then '["skein","garment","processedFiber"]'::jsonb
        end as families
      ) scopes
    ) || (
      select coalesce(jsonb_agg(bloom.value order by bloom.position), '[]')
      from bloom_fields bloom
      where not exists (
        select 1 from jsonb_array_elements(offering.fields) as existing(value)
        where existing.value->>'id' = bloom.value->>'id'
      )
    ) as fields
  from show_addons_private.offerings offering
  where offering.kind = 'contest'
    and offering.deleted_at is null
    and offering.contest_config->>'report_format' = 'narbc_wsg'
)
update show_addons_private.offerings offering
set contest_config = updated.contest_config, fields = updated.fields, updated_at = now()
from updated_offerings updated
where offering.id = updated.id and offering.deleted_at is null
  and (offering.contest_config, offering.fields) is distinct from (updated.contest_config, updated.fields);
