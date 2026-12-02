-- Run in the production SQL Editor before the release, then repeat after Part 2.
-- This script has no writes, including on a database without storage_recovery.
begin read only;

with containers as (
  select character.id as character_id, character.name as character_name,
    item.item_name, item.id as container_id, item.display_name, item.slot_index,
    character.owner_user_id, item.storage_capacity, item.storage_active,
    coalesce((to_jsonb(item)->>'storage_recovery')::boolean, false) as recovery,
    item.created_at, item.parent_item_id, item.loadout_slot, item.is_storage,
    case
      when public.normalize_item_type(item.item_type) = 'storage' and lower(item.item_name) like '%wagon home%' then 'wagon-home'
      when public.normalize_item_type(item.item_type) = 'storage' and lower(item.item_name) like '%caged wagon%' then 'caged-wagon'
      else public.additional_storage_kind(item.item_name, item.item_type)
    end as storage_kind,
    children.total as direct_contents
  from public.inventory_items item
  join public.characters character on character.id = item.character_id
  cross join lateral (select count(*) as total from public.inventory_items child where child.parent_item_id = item.id) children
  where item.is_storage or public.normalize_item_type(item.item_type) = 'storage'
), eligible as (
  select *,
    count(*) filter (where storage_active) over (partition by character_id, storage_kind) as active_count
  from containers
  where storage_kind is not null and is_storage and not recovery
    and parent_item_id is null and loadout_slot is null
), ranked as (
  select *, row_number() over (partition by character_id, storage_kind
    order by (active_count = 1 and storage_active) desc, (direct_contents > 0) desc,
      storage_active desc, created_at, container_id) as preferred
  from eligible
), report as (
  select c.character_name, c.owner_user_id, c.container_id, c.item_name, c.display_name, c.storage_kind,
    c.storage_capacity, c.direct_contents, c.slot_index,
    case when c.recovery then 'Temporary Storage'
      when c.storage_active then 'Additional Storage'
      when c.parent_item_id is not null then 'Nested'
      when c.loadout_slot is not null then 'Loadout'
      else 'Regular inventory' end as current_location,
    coalesce(r.active_count > 1, false) as duplicate_active,
    case
      when c.recovery and c.direct_contents = 0 then 'Return to regular inventory when a slot opens'
      when c.recovery then 'Already withdrawal only'
      when r.container_id is null and (c.storage_active or c.direct_contents > 0
        or (c.storage_kind is not null and (not c.is_storage or c.loadout_slot is not null
          or (c.parent_item_id is not null and c.storage_kind in ('wagon-home','caged-wagon'))))) then 'Review unusual type or placement manually'
      when r.container_id is null then 'No assigned storage change'
      when r.preferred = 1 and not c.storage_active then 'Activate this exact container'
      when r.preferred = 1 then 'Keep active'
      when c.direct_contents > 0 then 'Place in Temporary Storage with contents intact'
      when c.storage_active then 'Return empty duplicate to regular inventory when a slot opens'
      else 'Keep empty duplicate in regular inventory'
    end as proposed_action
  from containers c left join ranked r using (container_id)
), inventory_totals as (
  select count(*) as item_instances,
    count(*) filter (where is_storage) as container_instances,
    count(*) filter (where parent_item_id is not null) as contained_instances
  from public.inventory_items
)
select report.*, inventory_totals.*
from inventory_totals left join report on true
order by (character_name ilike '%rylas%') desc, character_name, storage_kind, container_id;

commit;
