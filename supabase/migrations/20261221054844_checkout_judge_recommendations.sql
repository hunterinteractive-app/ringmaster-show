-- Optional checkout recommendations, enabled separately for each show.
create table show_registration_private.judge_recommendation_creators (
  creator_user_id uuid primary key references auth.users(id) on delete cascade
);

create table show_registration_private.judge_recommendation_surveys (
  show_id uuid primary key references public.shows(id) on delete cascade,
  recommendation_year integer not null check (recommendation_year between 1900 and 9999),
  enabled boolean not null,
  prompt text not null check (length(btrim(prompt)) between 1 and 500 and prompt ~ '[^[:space:]]')
);

create table show_registration_private.judge_recommendation_responses (
  cart_id uuid not null references public.entry_carts(id) on delete cascade,
  recommendation_year integer not null,
  respondent_name text,
  suggestions jsonb not null,
  responded_at timestamptz not null default now(),
  primary key (cart_id, recommendation_year)
);

alter table show_registration_private.judge_recommendation_creators enable row level security;
alter table show_registration_private.judge_recommendation_surveys enable row level security;
alter table show_registration_private.judge_recommendation_responses enable row level security;
revoke all on show_registration_private.judge_recommendation_creators,
  show_registration_private.judge_recommendation_surveys,
  show_registration_private.judge_recommendation_responses from public, anon, authenticated;

-- Show staff can update show records. Require trusted authorization before
-- changing a show's creator to an account with access to this feature.
create function show_registration_private.guard_judge_recommendation_creator()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null and new.created_by is distinct from auth.uid()
    and exists (
      select 1 from show_registration_private.judge_recommendation_creators
      where creator_user_id = new.created_by
    )
    and not coalesce(public.is_super_admin(auth.uid()), false) then
    raise exception 'You cannot assign this show creator.' using errcode = '42501';
  end if;
  return new;
end;
$$;

create trigger guard_judge_recommendation_creator
before update of created_by on public.shows
for each row when (old.created_by is distinct from new.created_by)
execute function show_registration_private.guard_judge_recommendation_creator();

create function show_registration_private.judge_recommendations_allowed(p_show_id uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.shows s
    join show_registration_private.judge_recommendation_creators c on c.creator_user_id = s.created_by
    where s.id = p_show_id
  );
$$;

create function show_registration_private.can_manage_judge_recommendations(p_show_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select case
    when auth.uid() is not null and public.user_can_manage_show_settings(p_show_id)
    then show_registration_private.judge_recommendations_allowed(p_show_id)
    else false
  end;
$$;

create function show_registration_private.recommendable_judges()
returns table (id uuid, name text, judge_number text)
language sql stable set search_path = '' as $$
  select j.id, label.name, j.arba_judge_number::text
  from public.judges j
  cross join lateral (select coalesce(
    nullif(btrim(j.display_name), ''), nullif(btrim(j.name), ''),
    nullif(btrim(concat_ws(' ', j.first_name, j.last_name)), '')
  ) as name) label
  where j.is_active and label.name is not null;
$$;

create function show_registration_private.checkout_judge_recommendations(p_cart_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  cart public.entry_carts%rowtype;
  survey show_registration_private.judge_recommendation_surveys%rowtype;
begin
  cart := show_addons_private.assert_cart(p_cart_id);
  if cart.status <> 'active' or cart.active_payment_session_id is not null then
    return '{}'::jsonb;
  end if;

  select cfg.* into survey
  from show_registration_private.judge_recommendation_surveys cfg
  join public.shows s on s.id = cfg.show_id
  where cfg.show_id = cart.show_id and cfg.enabled and s.is_published
    and not coalesce(s.is_locked, false) and s.finalized_at is null
    and show_registration_private.judge_recommendations_allowed(cart.show_id);
  if not found or exists (
    select 1 from show_registration_private.judge_recommendation_responses r
    where r.cart_id = cart.id and r.recommendation_year = survey.recommendation_year
  ) then
    return '{}'::jsonb;
  end if;

  return jsonb_build_object('judge_recommendations', jsonb_build_object(
    'year', survey.recommendation_year,
    'prompt', survey.prompt,
    'judges', (select coalesce(jsonb_agg(to_jsonb(j) order by lower(j.name), j.id), '[]'::jsonb)
      from show_registration_private.recommendable_judges() j)
  ));
end;
$$;

create function show_registration_private.save_judge_recommendations(
  p_cart_id uuid, p_year integer, p_judge_ids uuid[], p_write_ins text[]
) returns void language plpgsql security definer set search_path = '' as $$
declare
  cart public.entry_carts%rowtype;
  suggestions jsonb;
  respondent text;
begin
  cart := show_addons_private.assert_cart(p_cart_id, true);
  if not exists (
    select 1
    from show_registration_private.judge_recommendation_surveys cfg
    join public.shows s on s.id = cfg.show_id
    where cfg.show_id = cart.show_id and cfg.enabled
      and cfg.recommendation_year = p_year and s.is_published
      and not coalesce(s.is_locked, false) and s.finalized_at is null
      and show_registration_private.judge_recommendations_allowed(cart.show_id)
  ) then
    raise exception 'This checkout survey is no longer available.';
  end if;

  if exists (
    select 1 from unnest(p_judge_ids) as chosen(id)
    where not exists (
      select 1 from show_registration_private.recommendable_judges() j where j.id = chosen.id
    )
  ) then
    raise exception 'One of the selected judges is no longer listed. Use the write-in field for that name.';
  end if;
  if coalesce(octet_length(array_to_string(p_write_ins, '')), 0) > 24000 or exists (
    select 1 from unnest(p_write_ins) as typed(name)
    where length(btrim(name)) > 160 or name ~ '[[:cntrl:]]'
  ) then
    raise exception 'Enter write-ins as separate judge names, up to 160 characters each.';
  end if;

  with directory as materialized (
    select * from show_registration_private.recommendable_judges()
  ), write_ins as (
    select distinct btrim(regexp_replace(name, '[[:space:]]+', ' ', 'g')) as name
    from unnest(p_write_ins) as typed(name) where btrim(name) <> ''
  ), suggestions_by_name as (
    select j.id, j.name, j.judge_number from directory j where j.id = any(p_judge_ids)
    union all
    select match.id, coalesce(match.name, w.name), match.judge_number
    from write_ins w
    left join lateral (
      select j.* from directory j where lower(j.name) = lower(w.name)
        and 1 = (select count(*) from directory x where lower(x.name) = lower(w.name))
    ) match on true
  ), distinct_suggestions as (
    select distinct on (coalesce(id::text, lower(name))) id, name, judge_number
    from suggestions_by_name order by coalesce(id::text, lower(name)), name
  )
  select coalesce(jsonb_agg(to_jsonb(s) order by lower(s.name), s.id), '[]'::jsonb)
    into suggestions from distinct_suggestions s;

  select nullif(btrim(p.display_name), '') into respondent
  from public.profiles p where p.user_id = auth.uid();

  insert into show_registration_private.judge_recommendation_responses(
    cart_id, recommendation_year, respondent_name, suggestions
  ) values (cart.id, p_year, respondent, suggestions)
  on conflict (cart_id, recommendation_year) do update
    set respondent_name = excluded.respondent_name, suggestions = excluded.suggestions,
      responded_at = now();
end;
$$;

create function show_registration_private.manage_judge_recommendation_survey(
  p_show_id uuid, p_year integer, p_enabled boolean, p_prompt text
) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform show_addons_private.assert_secretary(p_show_id);
  if not show_registration_private.can_manage_judge_recommendations(p_show_id) then
    raise exception 'Judge recommendations are unavailable for this show.' using errcode = '42501';
  end if;
  if p_year is null or p_year not between 1900 and 9999 or p_enabled is null then
    raise exception 'Enter a four-digit convention year.';
  end if;
  if p_prompt is null or length(btrim(p_prompt)) > 500 or p_prompt !~ '[^[:space:]]' then
    raise exception 'Enter a checkout question of up to 500 characters.';
  end if;
  insert into show_registration_private.judge_recommendation_surveys(show_id, recommendation_year, enabled, prompt)
  values (p_show_id, p_year, p_enabled, btrim(p_prompt))
  on conflict (show_id) do update
    set recommendation_year = excluded.recommendation_year, enabled = excluded.enabled, prompt = excluded.prompt;
end;
$$;

create function show_registration_private.judge_recommendation_report(p_show_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  survey show_registration_private.judge_recommendation_surveys%rowtype;
  responses jsonb;
begin
  if not show_registration_private.can_manage_judge_recommendations(p_show_id) then
    raise exception 'Judge recommendations are unavailable for this show.' using errcode = '42501';
  end if;

  select * into survey
    from show_registration_private.judge_recommendation_surveys where show_id = p_show_id;

  -- Count one response per checkout household and year. A skipped or
  -- abandoned checkout cannot replace a completed recommendation.
  select coalesce(jsonb_agg(to_jsonb(r) order by r.responded_at desc), '[]'::jsonb)
  into responses from (
    select distinct on (c.user_id, r.recommendation_year)
      r.recommendation_year, r.respondent_name, r.suggestions, r.responded_at
    from show_registration_private.judge_recommendation_responses r
    join public.entry_carts c on c.id = r.cart_id
    where c.show_id = p_show_id and c.status = 'submitted' and r.suggestions <> '[]'::jsonb
    order by c.user_id, r.recommendation_year, r.responded_at desc, r.cart_id
  ) r;

  return jsonb_build_object('year', survey.recommendation_year, 'enabled', coalesce(survey.enabled, false),
    'prompt', survey.prompt, 'responses', responses);
end;
$$;

-- The cart already calls this for online, pay-at-show, and free checkout.
-- Older clients ignore the optional survey field.
create or replace function public.get_cart_registration_requirements(p_cart_id uuid)
returns jsonb language sql security invoker set search_path = '' as $$
  select show_registration_private.requirements(p_cart_id)
    || show_registration_private.checkout_judge_recommendations(p_cart_id);
$$;

create function public.save_cart_judge_recommendations(
  p_cart_id uuid, p_year integer, p_judge_ids uuid[], p_write_ins text[]
) returns void language sql security invoker set search_path = '' as $$
  select show_registration_private.save_judge_recommendations(p_cart_id, p_year, p_judge_ids, p_write_ins);
$$;

create function public.can_manage_show_judge_recommendations(p_show_id uuid)
returns boolean language sql stable security invoker set search_path = '' as $$
  select show_registration_private.can_manage_judge_recommendations(p_show_id);
$$;

create function public.set_show_judge_recommendations(p_show_id uuid, p_year integer, p_enabled boolean, p_prompt text)
returns void language sql security invoker set search_path = '' as $$
  select show_registration_private.manage_judge_recommendation_survey(p_show_id, p_year, p_enabled, p_prompt);
$$;

create function public.get_show_judge_recommendations(p_show_id uuid)
returns jsonb language sql security invoker set search_path = '' as $$
  select show_registration_private.judge_recommendation_report(p_show_id);
$$;

revoke all on function show_registration_private.recommendable_judges(),
  show_registration_private.guard_judge_recommendation_creator(),
  show_registration_private.judge_recommendations_allowed(uuid),
  show_registration_private.can_manage_judge_recommendations(uuid),
  show_registration_private.checkout_judge_recommendations(uuid),
  show_registration_private.save_judge_recommendations(uuid, integer, uuid[], text[]),
  show_registration_private.manage_judge_recommendation_survey(uuid, integer, boolean, text),
  show_registration_private.judge_recommendation_report(uuid),
  public.save_cart_judge_recommendations(uuid, integer, uuid[], text[]),
  public.can_manage_show_judge_recommendations(uuid),
  public.set_show_judge_recommendations(uuid, integer, boolean, text),
  public.get_show_judge_recommendations(uuid)
from public, anon, authenticated;

grant execute on function show_registration_private.can_manage_judge_recommendations(uuid),
  show_registration_private.checkout_judge_recommendations(uuid),
  show_registration_private.save_judge_recommendations(uuid, integer, uuid[], text[]),
  show_registration_private.manage_judge_recommendation_survey(uuid, integer, boolean, text),
  show_registration_private.judge_recommendation_report(uuid),
  public.save_cart_judge_recommendations(uuid, integer, uuid[], text[]),
  public.can_manage_show_judge_recommendations(uuid),
  public.set_show_judge_recommendations(uuid, integer, boolean, text),
  public.get_show_judge_recommendations(uuid)
to authenticated;

notify pgrst, 'reload schema';
