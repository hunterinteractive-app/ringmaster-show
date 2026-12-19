-- Czech Frosty Rabbit Club sweepstakes rules, Article II, Rule 5(B).
-- Both breed awards use the total judged breed population. Keep the rest
-- of the existing points profile outside this correction.
insert into public.breed_rules_matrix (
  breed_name, engine_family, class_points_model, placement_depth, multiplier_type,
  place_1, place_2, place_3, place_4, place_5,
  uses_bob_points, uses_bos_points, bob_points, bosb_points, bob_basis, bos_basis,
  tracks_open, tracks_youth, status, rule_source, verification_status
) values (
  'Czech Frosty', 'DEFAULT_STANDARD', 'MULTIPLIER_BY_CLASS_SIZE', 5, 'ENTRY_COUNT',
  6, 4, 3, 2, 1,
  true, true, 2, 1, 'BREED_COUNT', 'BREED_COUNT',
  true, true, 'review', 'CFRC Article II Rule 5(B) for breed awards', 'provisional'
)
on conflict (breed_name) do update set
  uses_bob_points = excluded.uses_bob_points,
  uses_bos_points = excluded.uses_bos_points,
  bob_points = excluded.bob_points,
  bosb_points = excluded.bosb_points,
  bob_basis = excluded.bob_basis,
  bos_basis = excluded.bos_basis,
  updated_at = now();
