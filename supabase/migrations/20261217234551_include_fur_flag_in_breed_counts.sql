-- Fur/Wool rows can carry a regular age class in older entries. Include the
-- stored flag so both Breed Counts views can filter the same rows accurately.
create or replace function public.report_entries_by_breed_section_bundle(
  p_show_id uuid,
  p_include_scratched boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_sections jsonb;
  v_rows jsonb;
begin
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', s.id,
      'letter', s.letter,
      'display_name', s.display_name,
      'kind', s.kind,
      'is_enabled', s.is_enabled,
      'sort_order', s.sort_order
    )
    order by case when s.kind = 'open' then 0 when s.kind = 'youth' then 1 else 99 end,
      coalesce(s.sort_order, 9999), coalesce(s.letter, '')
  ), '[]'::jsonb)
  into v_sections
  from public.show_sections s
  where s.show_id = p_show_id and s.is_enabled;

  select coalesce(jsonb_agg(to_jsonb(entry)), '[]'::jsonb)
  into v_rows
  from (
    select e.section_id, e.breed, e.variety, e.class_name, e.sex, e.exhibitor_id,
      e.species::text as species, e.scratched_at, coalesce(e.is_fur, false) as is_fur
    from public.entries e
    where e.show_id = p_show_id
      and (p_include_scratched or (e.scratched_at is null and coalesce(e.status, '') <> 'scratched'))
  ) entry;

  return jsonb_build_object('sections', v_sections, 'rows', v_rows);
end;
$function$;
