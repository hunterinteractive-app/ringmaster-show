-- Add saved Checkered Giant age awards to the report feed. Sweepstakes scores
-- come from a separate calculation and these awards carry no scoring category.
do $migration$
declare
  v_function regprocedure := 'public.report_results_awards_for_breed_detail(uuid,text,text,text)'::regprocedure;
  v_original text := pg_get_functiondef(v_function);
  v_updated text;
  v_award_code constant text := $code$
    case regexp_replace(upper(btrim(%s)), ' (OF )?BREED$', '')
      when 'BEST JUNIOR' then 'BJB'
      when 'BJB' then 'BJB'
      when 'BEST INTERMEDIATE' then 'BIB'
      when 'BIB' then 'BIB'
      when 'BEST SENIOR' then 'BSB'
      when 'BSB' then 'BSB'
    end
  $code$;
begin
  if pg_get_function_result(v_function) = 'SETOF jsonb' then
    -- The local baseline already returns every award in each matching breed.
    v_updated := replace(
      v_original,
      $old$'award_code', a.award_code, 'award', a.award,$old$,
      format($new$'award_code', case when lower(btrim(e.breed)) = 'checkered giant'
        then coalesce(%s, a.award_code) else a.award_code end, 'award', a.award,$new$,
        format(v_award_code, 'a.award_code'))
    );
  else
    -- Keep the existing breed and overall results, and deduplicate old and new
    -- spellings of the same age award on a winner before combining the rows.
    v_updated := replace(
      v_original,
      $old$)

select
  x.entry_id,$old$,
      format($new$),

checkered_giant_age_awards as (
  select distinct
    bdr.entry_id,
    code.award_code,
    bdr.exhibitor_label,
    bdr.breed_name,
    bdr.variety_name,
    bdr.group_name,
    bdr.class_name,
    bdr.sex,
    bdr.tattoo,
    bdr.animal_label
  from breed_detail_rows bdr
  join raw_awards ra on ra.entry_id = bdr.entry_id
  cross join lateral (select %s as award_code) code
  where lower(btrim(bdr.breed_name)) = 'checkered giant'
    and code.award_code is not null
)

select
  x.entry_id,$new$, format(v_award_code, 'ra.raw_award_code'))
    );
    if v_updated = v_original then
      raise exception 'Could not locate the breed detail award selection';
    end if;
    v_original := v_updated;
    v_updated := replace(
      v_original,
      $old$select * from breed_awards
) x$old$,
      $new$select * from breed_awards
  union all
  select * from checkered_giant_age_awards
) x$new$
    );
  end if;

  if v_updated = v_original then
    raise exception 'Could not locate the breed detail report award output';
  end if;

  execute v_updated;
end;
$migration$;
