-- Keep the same competition identity for legacy labels and DOB verification notes.
-- A commercial row we cannot identify remains subject to the original duplicate guard.
create function cart_review_private.entry_competition(
  p_show_id uuid, p_species text, p_breed text, p_variety text,
  p_class_name text, p_is_fur boolean
) returns text language sql stable set search_path='' as $$
  with labels as (
    select cart_review_private.normalized(p_variety) as variety,
      cart_review_private.normalized(split_part(p_class_name,'•',1)) as class_name
  )
  select case
    when p_is_fur or cart_review_private.normalized(p_species)<>'rabbit'
      or cart_review_private.normalized(p_breed)<>'commercial' then 'breed'
    else coalesce(
      (select aliases.code
       from unnest(array[l.variety,l.class_name]) with ordinality as label(name,priority)
       join (values
         ('single_fryer','single_fryer'), ('single fryer','single_fryer'),
         ('single fryers','single_fryer'), ('fryer','single_fryer'), ('fryers','single_fryer'),
         ('roaster','roaster'), ('roasters','roaster'),
         ('stewer','stewer'), ('stewers','stewer')
       ) aliases(name,code) using (name)
       order by label.priority limit 1),
      (select min(c.class_code) from public.show_commercial_classes c
       where c.show_id=p_show_id and c.class_code in ('single_fryer','roaster','stewer')
         and cart_review_private.normalized(c.display_name) in (l.variety,l.class_name)
         and cart_review_private.normalized(c.display_name)<>''
       having count(*)=1)
    )
  end from labels l;
$$;
revoke all on function cart_review_private.entry_competition(uuid,text,text,text,text,boolean)
  from public, anon, authenticated;

create or replace function cart_review_private.matches(p_cart_id uuid)
returns table (
  match_key text, item_id uuid, other_id uuid, already_submitted boolean,
  section_id uuid, tattoo text, exhibitor_name text, other_exhibitor_name text,
  already_same_animal boolean, confirmed boolean
)
language sql stable set search_path='' as $$
  with cart as (
    select id,show_id,user_id from public.entry_carts
    where id=p_cart_id and status='active'
  ), draft as materialized (
    select i.id,i.section_id,i.animal_id,i.exhibitor_id,i.tattoo,
      coalesce(i.is_fur,false) as fur,
      cart_review_private.entry_competition(c.show_id,i.species::text,i.breed,
        i.variety,i.class_name,coalesce(i.is_fur,false)) as competition,
      cart_review_private.animal_signature(i.species::text,i.tattoo,i.breed,i.variety,
        i.sex,i.class_name,coalesce(i.is_fur,false),i.fur_variety) as signature
    from cart c join public.entry_cart_items i on i.cart_id=c.id
    where not coalesce(i.is_show_addon_carrier,false)
      and not coalesce(i.is_checkin_fee_carrier,false)
      and not coalesce(i.is_exhibitor_fee_carrier,false) and i.meat_pen_id is null
  ), other_lines as (
    select d.*,false as submitted from draft d
    union all
    select e.id,e.section_id,e.animal_id,e.exhibitor_id,e.tattoo,
      coalesce(e.is_fur,false),
      cart_review_private.entry_competition(c.show_id,e.species::text,e.breed,
        e.variety,e.class_name,coalesce(e.is_fur,false)) as competition,
      cart_review_private.animal_signature(e.species::text,e.tattoo,e.breed,e.variety,
        e.sex,e.class_name,coalesce(e.is_fur,false),e.fur_variety),true
    from cart c join public.exhibitors x on x.owner_user_id=c.user_id
    join public.entries e on e.exhibitor_id=x.id and e.show_id=c.show_id
    where e.scratched_at is null and e.meat_pen_id is null
      and lower(coalesce(e.status,'')) not in ('scratched','deleted','removed','withdrawn','cancelled','canceled')
      and exists(select 1 from draft d where d.section_id=e.section_id)
  ), pairs as (
    select md5(jsonb_build_array(d.id,o.id,o.submitted,d.section_id,d.fur,
      d.exhibitor_id,o.exhibitor_id,d.animal_id,o.animal_id,d.signature,o.signature)::text) as key,
      d.id,o.id as other_id,o.submitted,d.section_id,d.tattoo,
      coalesce(nullif(x.showing_name,''),x.display_name,'Exhibitor') as exhibitor,
      coalesce(nullif(y.showing_name,''),y.display_name,'Exhibitor') as other_exhibitor,
      coalesce(d.animal_id=o.animal_id,false) as same_animal
    from draft d join other_lines o on o.section_id=d.section_id and o.fur=d.fur
      -- Only recognized distinct competitions bypass the saved-animal check.
      and (d.competition is null or o.competition is null or d.competition=o.competition)
      and (o.submitted or d.id<o.id)
      and (d.animal_id=o.animal_id or (d.signature[2]<>'' and d.signature=o.signature))
    left join public.exhibitors x on x.id=d.exhibitor_id
    left join public.exhibitors y on y.id=o.exhibitor_id
  )
  select p.key,p.id,p.other_id,p.submitted,p.section_id,p.tattoo,p.exhibitor,p.other_exhibitor,
    p.same_animal,(ack.match_key is not null)
  from pairs p left join cart_review_private.confirmed_matches ack
    on ack.cart_id=p_cart_id and ack.match_key=p.key and not p.same_animal;
$$;
