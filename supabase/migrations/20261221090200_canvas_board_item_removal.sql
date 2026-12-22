-- Removing a design screen frame or a flow card from the Mac Canvas has to
-- remove the screen or flow itself. The Mac places every built screen and every
-- design flow that has no frame on the board, so a frame removed only from the
-- board came back the next time the Canvas opened.
--
-- Called only for an explicit delete on the Canvas (and its undo). Soft-deletes
-- or restores screens and flows of one chat:
-- * A screen that a live design flow still uses is never deleted on its own.
-- * A design flow takes the screens of its plan that no other live design flow
--   uses. A site flow takes no screens.
-- * Restoring a flow brings back every screen of its plan that a flow delete
--   removed (deleted_at equal to a deleted design flow's that lists the screen),
--   so undoing one of two flows that shared a screen brings that screen back.
--   Screens deleted on their own get a different stamp and stay deleted.
-- * A screen whose key or flow node a newer live screen took stays deleted.

create function public.set_canvas_items_deleted(
  target_room_id uuid,
  target_screen_ids uuid[],
  target_flow_ids uuid[],
  make_deleted boolean
) returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  screen_stamp timestamptz := clock_timestamp();
  flow_stamp timestamptz := screen_stamp + interval '1 microsecond';
  screen_ids uuid[] := coalesce(target_screen_ids, '{}');
  flow_ids uuid[] := coalesce(target_flow_ids, '{}');
begin
  if auth.uid() is null or target_room_id is null or not public.can_edit_room(target_room_id) then
    raise exception 'not_authorized' using errcode = 'P0001';
  end if;
  if cardinality(screen_ids) > 200 or cardinality(flow_ids) > 200 or make_deleted is null then
    raise exception 'invalid_canvas_items' using errcode = '22023';
  end if;

  if make_deleted then
    update public.design_screens as screen
    set deleted_at = screen_stamp
    where screen.room_id = target_room_id and screen.deleted_at is null and screen.id = any(screen_ids)
      and (screen.screen_key is null or not exists (
        select 1 from public.design_flows as flow,
          jsonb_array_elements(flow.plan -> 'screens') as planned
        where flow.room_id = target_room_id and flow.kind = 'design' and flow.deleted_at is null
          and planned ->> 'key' = screen.screen_key));

    update public.design_flows
    set deleted_at = flow_stamp, updated_at = flow_stamp
    where room_id = target_room_id and deleted_at is null and id = any(flow_ids);

    update public.design_screens as screen
    set deleted_at = flow_stamp
    where screen.room_id = target_room_id
      and screen.deleted_at is null
      and screen.screen_key is not null
      and exists (
        select 1 from public.design_flows as flow,
          jsonb_array_elements(flow.plan -> 'screens') as planned
        where flow.room_id = target_room_id and flow.kind = 'design' and flow.id = any(flow_ids)
          and flow.deleted_at = flow_stamp and planned ->> 'key' = screen.screen_key)
      and not exists (
        select 1 from public.design_flows as other,
          jsonb_array_elements(other.plan -> 'screens') as planned
        where other.room_id = target_room_id and other.kind = 'design' and other.deleted_at is null
          and planned ->> 'key' = screen.screen_key);
    return;
  end if;

  -- Before the flows come back, while their deleted_at still identifies the screens they took.
  update public.design_screens as screen
  set deleted_at = null
  where screen.room_id = target_room_id and screen.deleted_at is not null
    and screen.screen_key is not null
    and exists (
      select 1 from public.design_flows as flow,
        jsonb_array_elements(flow.plan -> 'screens') as planned
      where flow.room_id = target_room_id and flow.kind = 'design' and flow.id = any(flow_ids)
        and flow.deleted_at is not null and planned ->> 'key' = screen.screen_key)
    and exists (
      select 1 from public.design_flows as taker,
        jsonb_array_elements(taker.plan -> 'screens') as planned
      where taker.room_id = target_room_id and taker.kind = 'design'
        and taker.deleted_at = screen.deleted_at and planned ->> 'key' = screen.screen_key)
    and not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.screen_key = screen.screen_key)
    and (screen.flow_node_id is null or not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.flow_node_id = screen.flow_node_id));

  update public.design_flows
  set deleted_at = null, updated_at = screen_stamp
  where room_id = target_room_id and deleted_at is not null and id = any(flow_ids);

  update public.design_screens as screen
  set deleted_at = null
  where screen.room_id = target_room_id and screen.deleted_at is not null
    and screen.id = any(screen_ids)
    and (screen.screen_key is null or not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.screen_key = screen.screen_key))
    and (screen.flow_node_id is null or not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.flow_node_id = screen.flow_node_id));
end;
$$;

revoke all on function public.set_canvas_items_deleted(uuid, uuid[], uuid[], boolean)
  from public, anon, authenticated, service_role;
grant execute on function public.set_canvas_items_deleted(uuid, uuid[], uuid[], boolean)
  to authenticated;
