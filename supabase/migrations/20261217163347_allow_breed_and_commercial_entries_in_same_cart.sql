begin;

set local lock_timeout = '3s';

-- A rabbit may enter the breed competition and separate commercial classes in
-- one section. Keep the original duplicate key for every other type of line.
create unique index entry_cart_items_unique_competition_line
  on public.entry_cart_items (
    cart_id, exhibitor_id, animal_id, section_id,
    coalesce(is_fur, false), coalesce(fur_variety, ''),
    (case when species = 'rabbit' and lower(btrim(breed)) = 'commercial'
          and not coalesce(is_fur, false)
      then regexp_replace(
        regexp_replace(
          lower(regexp_replace(btrim(coalesce(
            nullif(btrim(variety), ''), split_part(class_name, '•', 1), ''
          )), '[[:space:]]+', ' ', 'g')),
          '^(single[ _])?fryers?$', 'single_fryer'
        ),
        '^(roaster|stewer)s$', '\1'
      )
      else ''
    end)
  );

drop index if exists public.entry_cart_items_unique_line;

commit;
