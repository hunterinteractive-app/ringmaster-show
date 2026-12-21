-- A breed DQ is an editable recommendation in the Fur/Wool editor.
-- Preserve the server checks for the other breed eligibility conditions.
create or replace function checkout_private.guard_fur_result_eligibility()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  reason text;
begin
  if tg_op = 'UPDATE' and (
    new.is_fur, new.animal_id, new.show_id, new.section_id, new.exhibitor_id,
    new.result_status, new.fur_placement, new.placement, new.is_disqualified,
    new.is_shown, new.result_entered_at, to_jsonb(new)->>'fur_award'
  ) is not distinct from (
    old.is_fur, old.animal_id, old.show_id, old.section_id, old.exhibitor_id,
    old.result_status, old.fur_placement, old.placement, old.is_disqualified,
    old.is_shown, old.result_entered_at, to_jsonb(old)->>'fur_award'
  ) then
    return new;
  end if;

  if coalesce(new.is_fur, false) and (
    lower(coalesce(new.result_status, '')) = 'shown'
    or coalesce(new.fur_placement, 0) > 0
    or coalesce(new.placement, '') not in ('', '0')
    or coalesce(to_jsonb(new)->>'fur_award', '') <> ''
  ) then
    select blocked_reason into reason
      from public.report_fur_breed_eligibility(new.show_id, array[new.id]);
    if reason is not null and not starts_with(reason, 'Breed entry disqualified: ') then
      raise exception 'Fur / Wool result cannot be saved: %', reason;
    end if;
  end if;

  return new;
end;
$$;
