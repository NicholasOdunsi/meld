-- Removing a design screen frame or a flow card from the Mac Canvas has to
-- remove the screen or flow itself. The Mac places every built screen and every
-- design flow that has no frame on the board, so a frame removed only from the
-- board came back the next time the Canvas opened.
--
-- Called only for an explicit delete on the Canvas (and its undo). Soft-deletes
-- or restores screens and flows of one chat:
-- * Nothing the saved board still shows is deleted: the Mac saves the board
--   without the frame first, so a frame still there (another Mac put it back)
--   wins over an old pending delete.
-- * A screen that a live design flow still uses is never deleted on its own.
-- * A design flow takes the screens of its plan that no other live design flow
--   uses. A site flow takes no screens.
-- * Restoring a flow brings back, for each key of its plan, one screen a flow
--   delete removed (deleted_at equal to a deleted design flow's that lists the
--   key): its own first, then the newest. Screens deleted on their own get a
--   different stamp and stay deleted.
-- * At most one screen comes back per key and per flow node, and none whose key
--   or flow node a live screen already uses.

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
  shown text[];
begin
  if auth.uid() is null or target_room_id is null or not public.can_edit_room(target_room_id) then
    raise exception 'not_authorized' using errcode = 'P0001';
  end if;
  if cardinality(screen_ids) > 200 or cardinality(flow_ids) > 200 or make_deleted is null then
    raise exception 'invalid_canvas_items' using errcode = '22023';
  end if;

  if make_deleted then
    select coalesce(array_agg(lower(element ->> 'link')), '{}') into shown
    from public.room_excalidraw_boards as board,
      jsonb_array_elements(board.document -> 'elements') as element
    where board.room_id = target_room_id and element ->> 'link' is not null
      and coalesce((element ->> 'isDeleted')::boolean, false) = false;

    update public.design_screens as screen
    set deleted_at = screen_stamp
    where screen.room_id = target_room_id and screen.deleted_at is null and screen.id = any(screen_ids)
      and not ('orion-screen://ds-' || screen.id::text) = any(shown)
      and (screen.screen_key is null or not exists (
        select 1 from public.design_flows as flow,
          jsonb_array_elements(flow.plan -> 'screens') as planned
        where flow.room_id = target_room_id and flow.kind = 'design' and flow.deleted_at is null
          and planned ->> 'key' = screen.screen_key));

    update public.design_flows as flow
    set deleted_at = flow_stamp, updated_at = flow_stamp
    where flow.room_id = target_room_id and flow.deleted_at is null and flow.id = any(flow_ids)
      and not ('orion-flow://' || flow.id::text) = any(shown);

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
  with candidates as (
    select screen.id, screen.screen_key, screen.flow_node_id, screen.deleted_at,
      bool_or(flow.deleted_at = screen.deleted_at) as own
    from public.design_screens as screen
    join public.design_flows as flow
      on flow.room_id = target_room_id and flow.kind = 'design' and flow.id = any(flow_ids)
      and flow.deleted_at is not null
      and exists (select 1 from jsonb_array_elements(flow.plan -> 'screens') as planned
                  where planned ->> 'key' = screen.screen_key)
    where screen.room_id = target_room_id and screen.deleted_at is not null
      and screen.screen_key is not null
      and exists (
        select 1 from public.design_flows as taker,
          jsonb_array_elements(taker.plan -> 'screens') as planned
        where taker.room_id = target_room_id and taker.kind = 'design'
          and taker.deleted_at = screen.deleted_at and planned ->> 'key' = screen.screen_key)
    group by screen.id, screen.screen_key, screen.flow_node_id, screen.deleted_at
  ), by_key as (
    select *, row_number() over (partition by screen_key order by own desc, deleted_at desc, id) as key_rank
    from candidates
  ), by_node as (
    select *, row_number() over (partition by flow_node_id order by own desc, deleted_at desc, id) as node_rank
    from by_key where key_rank = 1
  )
  update public.design_screens as screen
  set deleted_at = null
  from by_node
  where screen.id = by_node.id
    and (by_node.flow_node_id is null or by_node.node_rank = 1)
    and not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.screen_key = by_node.screen_key)
    and (by_node.flow_node_id is null or not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.flow_node_id = by_node.flow_node_id));

  update public.design_flows
  set deleted_at = null, updated_at = screen_stamp
  where room_id = target_room_id and deleted_at is not null and id = any(flow_ids);

  -- Screens restored on their own: newest first, one per key and per flow node.
  with candidates as (
    select screen.id, screen.screen_key, screen.flow_node_id, screen.deleted_at,
      row_number() over (partition by coalesce(screen.screen_key, screen.id::text)
                         order by screen.deleted_at desc, screen.id) as key_rank
    from public.design_screens as screen
    where screen.room_id = target_room_id and screen.deleted_at is not null and screen.id = any(screen_ids)
  ), by_node as (
    select *, row_number() over (partition by coalesce(flow_node_id::text, id::text)
                                 order by deleted_at desc, id) as node_rank
    from candidates where key_rank = 1
  )
  update public.design_screens as screen
  set deleted_at = null
  from by_node
  where screen.id = by_node.id and by_node.node_rank = 1
    and (by_node.screen_key is null or not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.screen_key = by_node.screen_key))
    and (by_node.flow_node_id is null or not exists (
      select 1 from public.design_screens as live
      where live.room_id = target_room_id and live.deleted_at is null
        and live.flow_node_id = by_node.flow_node_id));
end;
$$;

revoke all on function public.set_canvas_items_deleted(uuid, uuid[], uuid[], boolean)
  from public, anon, authenticated, service_role;
grant execute on function public.set_canvas_items_deleted(uuid, uuid[], uuid[], boolean)
  to authenticated;
