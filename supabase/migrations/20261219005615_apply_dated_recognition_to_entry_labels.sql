-- PostgREST computed field for entry readers that do not use the judging RPCs.
create function public.entry_label_recognition_context(p_entry public.entries)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select case when public.is_cod_entry(p_entry.breed, p_entry.variety)
    then public.entry_recognition_context(p_entry.id)
  end;
$$;

revoke all on function public.entry_label_recognition_context(public.entries) from public, anon;
grant execute on function public.entry_label_recognition_context(public.entries) to authenticated, service_role;

-- Frosty competes in Group 5. Keep its catalog identity so the dated
-- recognition history still governs exhibition and competitive entries.
update public.varieties v
set group_id = g.id,
    updated_at = now()
from public.breeds b
join public.variety_groups g on g.breed_id = b.id
where v.breed_id = b.id
  and b.species = 'rabbit'
  and lower(btrim(b.name)) = 'netherland dwarf'
  and public.catalog_recognition_key(v.name) = 'frosty'
  and v.is_active
  and lower(btrim(g.name)) = 'group 5 - any other variety'
  and g.is_active
  and v.group_id is distinct from g.id;

notify pgrst, 'reload schema';
