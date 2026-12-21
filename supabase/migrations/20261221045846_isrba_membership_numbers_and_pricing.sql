-- Keep the optional club identifier alongside the renewal's member snapshot.
-- Existing selections and paid renewals can have no club number.
do $migration$
declare
  definition text := pg_get_functiondef('show_addons_private.isrba_renewal_data(public.entry_carts,jsonb)'::regprocedure);
  updated text;
begin
  updated := replace(definition, '  arba text;', E'  arba text;\n  membership_number text;');
  if updated = definition then
    raise exception 'ISRBA member variables not found';
  end if;
  definition := updated;

  updated := replace(definition,
    $old$    members := members || jsonb_build_array(jsonb_build_object($old$,
    $new$    membership_number := nullif(btrim(coalesce(person->>'isrba_membership_number', '')), '');
    if (person ? 'isrba_membership_number' and jsonb_typeof(person->'isrba_membership_number') not in ('string', 'null'))
      or length(membership_number) > 64 or membership_number ~ '[[:cntrl:]]' then
      raise exception 'Enter an ISRBA membership number up to 64 characters, or leave it blank.';
    end if;
    members := members || jsonb_build_array(jsonb_build_object(
      'isrba_membership_number', membership_number,$new$);
  if updated = definition then
    raise exception 'ISRBA member snapshot not found';
  end if;
  definition := updated;

  -- Include the dollar once in the renewal price, independent of term or roster size.
  updated := replace(definition, $old$'total_cents', annual_cents * duration,$old$,
    $new$'total_cents', annual_cents * duration + 100,$new$);
  if updated = definition then
    raise exception 'ISRBA renewal price not found';
  end if;
  execute updated;
end;
$migration$;

update show_addons_private.offerings
set price_cents = 900, updated_at = now()
where isrba_membership and deleted_at is null and price_cents is distinct from 900;
