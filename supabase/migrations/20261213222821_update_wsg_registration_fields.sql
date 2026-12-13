create or replace function show_addons_private.effective_fields(
  p_fields jsonb, p_data jsonb, p_division text
)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(jsonb_agg(value order by position), '[]')
  from jsonb_array_elements(p_fields) with ordinality as field(value, position)
  where (coalesce(value->>'only_category', '') = '' or value->>'only_category' = p_data->>'category')
    and (coalesce(value->>'only_division', '') = '' or value->>'only_division' = p_division)
    and (value->'wsg_garment_only' is distinct from 'true'::jsonb or p_data->>'category' like 'Garment %');
$$;

-- Keep the field IDs that existing drafts use for their fiber and notes answers.
-- Saved registration snapshots retain their original fields and answers.
with field_definitions as (
  select value, position
  from jsonb_array_elements('[
    {"id":"wsg_fiber_content","label":"Fiber content (breed/color)","type":"text","required":true,"only_category":"","only_division":""},
    {"id":"wsg_yarn_weight","label":"Yarn weight","type":"select","required":false,"options":["Fine","Medium","Novelty"]},
    {"id":"wsg_approx_wpi","label":"Approx. WPI","type":"number","required":false},
    {"id":"wsg_yards","label":"Yards","type":"number","required":false},
    {"id":"wsg_pattern_name_and_author","label":"Name of pattern and author","type":"text","required":false,"wsg_garment_only":true},
    {"id":"wsg_construction_techniques","label":"Construction techniques","type":"long_text","required":false,"wsg_garment_only":true}
  ]'::jsonb) with ordinality as field(value, position)
), renamed_notes(old_label, new_label) as (
  values
    ('fiber preparation or spinning notes', 'How fiber was prepared'),
    ('pattern credit or construction notes', 'Techniques used')
), updated_offerings as (
  select offering.id, (
    select jsonb_agg(field.value order by field.group_order, field.position)
    from (
      select
        case
          when field_name.is_fiber then existing.value ||
            '{"label":"Fiber content (breed/color)","required":true,"only_category":"","only_division":""}'::jsonb
          when renamed_notes.new_label is not null then
            existing.value || jsonb_build_object('label', renamed_notes.new_label)
          else existing.value
        end as value,
        case when field_name.is_fiber then 0 else 2 end as group_order,
        existing.position
      from jsonb_array_elements(offering.fields) with ordinality as existing(value, position)
      cross join lateral (
        select existing.value->>'id' = 'wsg_fiber_content'
          or lower(btrim(existing.value->>'label')) in (
            'fiber content and percentages', 'fiber content (breed/color)'
          ) as is_fiber
      ) field_name
      left join renamed_notes on renamed_notes.old_label = lower(btrim(existing.value->>'label'))
      where lower(btrim(existing.value->>'label')) <> 'weight (oz)'
        and existing.value->>'id' not in (
          select value->>'id' from field_definitions where position > 1
        )
      union all
      select definition.value,
        case when definition.value->'wsg_garment_only' = 'true'::jsonb then 3 else 1 end,
        definition.position
      from field_definitions definition
      where definition.position > 1 or not exists (
        select 1 from jsonb_array_elements(offering.fields) as existing(value)
        where lower(btrim(existing.value->>'label')) in (
          'fiber content and percentages', 'fiber content (breed/color)'
        )
           or existing.value->>'id' = 'wsg_fiber_content'
      )
    ) field
  ) as fields
  from show_addons_private.offerings offering
  where offering.kind = 'contest'
    and offering.deleted_at is null
    and offering.contest_config->>'report_format' = 'narbc_wsg'
)
update show_addons_private.offerings offering
set fields = updated.fields, updated_at = now()
from updated_offerings updated
where offering.id = updated.id
  and offering.deleted_at is null
  and offering.fields is distinct from updated.fields;
