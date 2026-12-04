-- Installs recipient-only gift notices and clears existing notices once.
-- Deletes read and unread notices for all accounts,
-- including campaign-wide announcements. Does not delete trades or inventory.
begin;

create or replace function public.notify_item_gift_recipient(
  p_giver public.profiles, p_sender public.characters, p_target public.characters, p_received text
)
returns void
language plpgsql
set search_path = public
as $$
begin
  if p_target.owner_user_id is null or p_target.owner_user_id is not distinct from p_sender.owner_user_id then
    return;
  end if;
  insert into public.campaign_notifications(recipient_user_id, title, body, notice_kind, source_type, location_name)
  values (p_target.owner_user_id, 'Gift received',
    case when p_giver.role = 'dm' then p_target.name || ' received ' || p_received || '.'
      else p_sender.name || ' sent ' || p_received || ' to ' || p_target.name || '.' end,
    'notice', 'gift', p_target.location_name);
end;
$$;
revoke execute on function public.notify_item_gift_recipient(public.profiles,public.characters,public.characters,text)
  from public,anon,authenticated;

create or replace function public.gift_inventory_item(
  p_session_token text,
  p_item_id uuid,
  p_target_character_id uuid,
  p_quantity numeric default 1
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_source public.inventory_items%rowtype;
  v_sender public.characters%rowtype;
  v_target public.characters%rowtype;
  v_label text;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_source from public.inventory_items where id = p_item_id;
  if v_source.id is null or v_source.character_id is null then raise exception 'Item was not found in a character inventory.'; end if;
  v_sender := public.assert_inventory_access(v_profile, v_source.character_id, false);
  select * into v_target from public.characters where id = p_target_character_id;
  if v_target.id is null or v_target.owner_user_id is null then raise exception 'Target character was not found or assigned.'; end if;
  if v_target.id = v_sender.id then raise exception 'Choose another character to gift this to.'; end if;
  if v_sender.owner_user_id is distinct from v_target.owner_user_id
    and v_profile.role <> 'dm'::public.user_role
    and not coalesce(v_target.gift_inventory_open, true)
  then
    raise exception 'This persons inventory is closed from gifting efforts and grows tired of your pranks';
  end if;
  v_label := public.transfer_trade_inventory_item(v_source.id, v_sender.id, v_target.id, p_quantity);
  perform public.notify_item_gift_recipient(v_profile, v_sender, v_target, v_label);
  return public.get_character_inventory(p_session_token, v_sender.id);
end;
$$;

with cleared as (
  delete from public.campaign_notifications
  returning id
)
select count(*) as notifications_cleared from cleared;

commit;
