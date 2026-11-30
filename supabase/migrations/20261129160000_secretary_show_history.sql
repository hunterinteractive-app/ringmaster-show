create or replace function public.secretary_show_history(p_show_id uuid)
returns jsonb
language plpgsql stable security invoker
set search_path = ''
as $$
declare
  history jsonb;
begin
  if not coalesce(public.user_can_manage_entries(p_show_id), false) then
    raise exception 'You do not have permission to view this show comparison.'
      using errcode = '42501';
  end if;

  with current_show as (
    select id, name, start_date, is_test, club_id,
      nullif(btrim(regexp_replace(lower(club_name), '[^[:alnum:]]+', ' ', 'g')), '') as club_key
    from public.shows
    where id = p_show_id and start_date is not null
  ), seasons as (
    select c.*, (c.start_date - make_interval(years => n))::date as anniversary, n
    from current_show c
    cross join generate_series(1, 5) as years(n)
  ), candidates as materialized (
    select p.id, p.name, p.start_date, s.n,
      abs(p.start_date - s.anniversary) as days_away,
      (extract(isodow from p.start_date) = extract(isodow from s.start_date)
       or (extract(isodow from p.start_date) >= 5
           and extract(isodow from s.start_date) >= 5)) as similar_weekend
    from seasons s
    join public.shows p on p.start_date between s.anniversary - 21 and s.anniversary + 21
      and p.start_date < date_trunc('year', s.start_date)::date
    where coalesce(p.end_date, p.start_date) < current_date
      and p.is_test = s.is_test
      and (p.is_published or p.is_locked)
      and case
        when p.club_id is not null and s.club_id is not null then p.club_id = s.club_id
        else s.club_key = nullif(
          btrim(regexp_replace(lower(p.club_name), '[^[:alnum:]]+', ' ', 'g')), ''
        )
      end
      and public.user_can_manage_entries(p.id)
      and exists (select 1 from public.entries e where e.show_id = p.id)
  ), names as (
    select id, name from current_show
    union all
    select id, name from candidates
  ), words as (
    select n.id,
      array_agg(w.word order by w.position) filter (where w.word is not null) as title,
      coalesce(array_agg(distinct w.word) filter (where w.word not in (
        'the', 'and', 'annual', 'show', 'shows', 'rabbit', 'rabbits', 'cavy', 'cavies', 'club'
      )), array[]::text[]) as keywords
    from names n
    left join lateral regexp_split_to_table(
      lower(regexp_replace(n.name, '[^[:alnum:]]+', ' ', 'g')), ' +'
    ) with ordinality as w(word, position) on w.word <> '' and w.word <> 'annual'
      and w.word !~ '^((19|20)[0-9]{2}|[0-9]+(st|nd|rd|th))$'
    group by n.id
  ), scored as (
    select c.*, shared.total as shared_words,
      case
        when p.title = target.title then 1
        -- Require at least half the distinct words in the combined names.
        when shared.total > 0
          and 3 * shared.total >= cardinality(p.keywords) + cardinality(target.keywords) then 2
        when c.days_away <= 7 and c.similar_weekend then 3
      end as match_rank
    from candidates c
    join words p on p.id = c.id
    join words target on target.id = p_show_id
    cross join lateral (
      select count(*) as total from unnest(p.keywords) as keyword(word)
      where keyword.word = any(target.keywords)
    ) shared
  ), ranked as (
    select *,
      count(*) filter (where match_rank = 3) over (partition by n) as weekend_options,
      row_number() over (partition by n order by match_rank, days_away, shared_words desc, id) as choice
    from scored
    where match_rank is not null
  ), matches as materialized (
    select distinct on (extract(year from start_date)) id, name, start_date, match_rank
    from ranked
    -- Skip a weekend-only guess if the same club has multiple possibilities.
    where choice = 1 and (match_rank < 3 or weekend_options = 1)
    order by extract(year from start_date), match_rank, days_away, id
  ), recent_matches as (
    select * from matches order by start_date desc limit 3
  ), totals as materialized (
    select m.*, public.secretary_show_overview(m.id) as metrics
    from recent_matches m
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'show_id', id,
    'show_name', name,
    'show_date', start_date,
    'match_type', case match_rank
      when 1 then 'name'
      when 2 then 'similar_name'
      else 'weekend'
    end,
    'active_entries', metrics->'active_entries',
    'exhibitors', metrics->'exhibitors'
  ) order by start_date desc), '[]'::jsonb) into history
  from totals;

  return history;
end;
$$;

revoke all on function public.secretary_show_history(uuid) from public, anon;
grant execute on function public.secretary_show_history(uuid) to authenticated, service_role;
