-- A recognized breed can still have an exhibition-only variety.
create or replace function public.entry_recognition_context(p_entry_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select jsonb_build_object(
    'recognition_status', public.catalog_recognition_status(
      context.species, e.breed, e.variety, context.judging_date
    ),
    'recognition_judging_date', context.judging_date,
    'breed_recognition_status', case when public.is_cod_entry(e.breed, '') then
      public.catalog_recognition_status(
        context.species, e.breed, '', context.judging_date
      )
    end
  )
  from public.entries e
  join public.shows sh on sh.id = e.show_id
  left join public.show_sections s on s.id = e.section_id and s.show_id = e.show_id
  cross join lateral (
    select case
      when lower(coalesce(e.species::text, '')) = 'cavy'
        or lower(e.sex) in ('boar', 'sow') then 'cavy'
      else 'rabbit'
    end as species, coalesce(s.judging_date, sh.start_date) as judging_date
  ) context
  where e.id = p_entry_id;
$$;
