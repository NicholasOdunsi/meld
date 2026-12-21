-- Removing a design screen frame or a flow card from the Mac Canvas has to
-- remove the screen or flow itself. The Mac places every built screen and every
-- design flow that has no frame on the board, so a frame removed only from the
-- board came back the next time the Canvas opened.
--
-- One call per board save: soft-deletes (or, for undo, restores) screens and
-- flows of one chat. A flow takes its screens with it unless another live flow
-- in the chat still uses them; restoring the flow brings back exactly the
-- screens removed with it (same deleted_at). A restored screen whose key or
-- flow node has been taken by a newer live screen stays deleted.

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
  stamp timestamptz := clock_timestamp();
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
    update public.design_screens
    set deleted_at = stamp
    where room_id = target_room_id and deleted_at is null and id = any(screen_ids);

    update public.design_flows
    set deleted_at = stamp, updated_at = stamp
    where room_id = target_room_id and deleted_at is null and id = any(flow_ids);

    update public.design_screens as screen
    set deleted_at = stamp
    where screen.room_id = target_room_id
      and screen.deleted_at is null
      and screen.screen_key is not null
      and exists (
        select 1 from public.design_flows as flow,
          jsonb_array_elements(flow.plan -> 'screens') as planned
        where flow.room_id = target_room_id and flow.id = any(flow_ids)
          and flow.deleted_at = stamp and planned ->> 'key' = screen.screen_key)
      and not exists (
        select 1 from public.design_flows as other,
          jsonb_array_elements(other.plan -> 'screens') as planned
        where other.room_id = target_room_id and other.deleted_at is null
          and planned ->> 'key' = screen.screen_key);
    return;
  end if;

  update public.design_screens as screen
  set deleted_at = null
  from public.design_flows as flow
  where flow.room_id = target_room_id and flow.id = any(flow_ids)
    and flow.deleted_at is not null
    and screen.room_id = target_room_id and screen.deleted_at = flow.deleted_at
    and (screen.screen_key is null or not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.screen_key = screen.screen_key))
    and (screen.flow_node_id is null or not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.flow_node_id = screen.flow_node_id));

  update public.design_flows
  set deleted_at = null, updated_at = stamp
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
