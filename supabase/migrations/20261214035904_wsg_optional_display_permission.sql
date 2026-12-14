-- Allow an optional display checkbox for every WSG class.
do $migration$
declare
  change record;
  definition text;
  updated text;
begin
  for change in
    select * from (values
      ('show_addons_private.registration_data(public.entry_carts,show_addons_private.offerings,uuid,jsonb,text)',
       $old$    if show_addons_private.wsg_class_family(d->>'category') = 'processedFiber' then
      d := d - 'wsg_display_allowed';
    end if;
$old$),
      ('show_addons_private.save_registration(uuid,uuid,uuid,integer,jsonb,text,text,jsonb,uuid,boolean)',
       $old$      if jsonb_typeof(data->'wsg_display_allowed') is distinct from 'boolean' then
        raise exception 'Choose Yes or No for display permission.';
      end if;
$old$)
    ) as changes(signature, old_text)
  loop
    definition := pg_get_functiondef(change.signature::regprocedure);
    updated := replace(definition, change.old_text, '');
    if updated = definition then
      raise exception 'WSG display permission migration did not match %.', change.signature;
    end if;
    execute updated;
  end loop;
end;
$migration$;
