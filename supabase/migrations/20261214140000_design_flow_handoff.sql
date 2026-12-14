-- A flow may start from or end on a screen another flow already owns. After the new
-- screens are built, that existing screen is edited (not copied) so the new button
-- is a real control. The edit's task id is stored on the plan, which already allows
-- extra keys, so older plans stay valid.

create or replace function public.read_design_flow_state(target_flow_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with flow as (
    select *
    from public.design_flows
    where id = target_flow_id
      and deleted_at is null
      and kind = 'design'
      and public.is_room_participant(room_id)
  ),
  plan_keys as (
    select item ->> 'key' as plan_key
    from flow, jsonb_array_elements(flow.plan -> 'screens') as item
  ),
  handoff_items as (
    select item ->> 'screenKey' as screen_key,
      case
        when coalesce(item ->> 'taskId', '') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        then (item ->> 'taskId')::uuid
        else null
      end as task_id
    from flow
    cross join lateral jsonb_array_elements(
      case
        when jsonb_typeof(flow.plan -> 'handoffs') = 'array' then flow.plan -> 'handoffs'
        else '[]'::jsonb
      end
    ) as item
  ),
  tasks as (
    select task.id, task.instruction, task.result_json,
      case
        when task.status in ('queued', 'waiting_for_device', 'ready_to_run', 'running') then 'pending'
        when task.status = 'completed' then 'completed'
        else 'failed'
      end as task_state
    from public.ai_tasks as task, flow
    where task.id in (flow.plan_task_id, flow.build_task_id, flow.side_build_task_id)
      or task.id in (select handoff_items.task_id from handoff_items where handoff_items.task_id is not null)
  )
  select jsonb_build_object(
    'flow', jsonb_build_object(
      'id', flow.id, 'roomId', flow.room_id, 'name', flow.name, 'status', flow.status,
      'plan', flow.plan, 'buildTaskId', flow.build_task_id, 'sideBuildTaskId', flow.side_build_task_id),
    'planTask', (
      select jsonb_build_object(
        'state', case
          when tasks.task_state = 'completed'
            and (tasks.result_json ->> 'kind' is distinct from 'design_flow_plan'
              or tasks.result_json ->> 'partial' is distinct from 'false')
            then 'failed'
          else tasks.task_state
        end,
        'result', case when tasks.task_state = 'completed' then tasks.result_json -> 'payload' end,
        'instruction', tasks.instruction)
      from tasks
      where tasks.id = flow.plan_task_id),
    'mainBuild', (select tasks.task_state from tasks where tasks.id = flow.build_task_id),
    'sideBuild', (select tasks.task_state from tasks where tasks.id = flow.side_build_task_id),
    'handoffs', coalesce((
      select jsonb_agg(jsonb_build_object(
        'screenKey', handoff_items.screen_key,
        'state', coalesce((select tasks.task_state from tasks where tasks.id = handoff_items.task_id), 'pending')
      ))
      from handoff_items
      where handoff_items.screen_key is not null
    ), '[]'::jsonb),
    'builtScreens', coalesce((
      select jsonb_agg(jsonb_build_object('id', screen.id, 'key', screen.screen_key)
        order by screen.created_at, screen.id)
      from public.design_screens as screen
      where screen.room_id = flow.room_id
        and screen.deleted_at is null
        and screen.state = 'built'
        and screen.screen_key in (select plan_key from plan_keys)), '[]'::jsonb),
    'takenKeys', coalesce((
      select jsonb_agg(distinct taken.taken_key)
      from (
        select screen.screen_key as taken_key
        from public.design_screens as screen
        where screen.room_id = flow.room_id and screen.deleted_at is null and screen.screen_key is not null
        union
        select item ->> 'key'
        from public.design_flows as other, jsonb_array_elements(other.plan -> 'screens') as item
        where other.room_id = flow.room_id and other.id <> flow.id and other.deleted_at is null
          and other.kind = 'design' and other.status <> 'failed'
      ) as taken
      where taken.taken_key is not null), '[]'::jsonb),
    'existingScreens', coalesce((
      select jsonb_agg(jsonb_build_object('key', recent.screen_key, 'name', recent.name) order by recent.created_at)
      from (
        select screen.screen_key, screen.name, screen.created_at
        from public.design_screens as screen
        where screen.room_id = flow.room_id and screen.deleted_at is null and screen.screen_key is not null
        order by screen.created_at desc
        limit 40
      ) as recent), '[]'::jsonb),
    'existingLayouts', coalesce((
      select jsonb_agg(jsonb_build_object('key', layout.layout_key, 'name', layout.name) order by layout.created_at)
      from public.design_layouts as layout
      where layout.room_id = flow.room_id and layout.deleted_at is null and layout.layout_key is not null), '[]'::jsonb)
  )
  from flow;
$$;
revoke all on function public.read_design_flow_state(uuid) from public, anon, service_role;
grant execute on function public.read_design_flow_state(uuid) to authenticated;

-- Edits the screen the room already has. The first caller queues the generation;
-- every later call for the same screen gets that task back.
create function public.start_design_flow_handoff(
  target_flow_id uuid,
  target_screen_key text,
  target_instruction text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  flow public.design_flows;
  found public.design_screens;
  existing_task text;
  task jsonb;
begin
  if auth.uid() is null
    or target_screen_key is null
    or target_screen_key !~ '^[a-z][a-z0-9_-]{0,63}$'
    or target_instruction is null
    or char_length(btrim(target_instruction)) = 0
  then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;

  select * into flow
  from public.design_flows
  where id = target_flow_id and deleted_at is null
  for update;

  if flow.id is null
    or flow.kind <> 'design'
    or flow.status <> 'building'
    or not public.can_edit_room(flow.room_id)
    or not exists (
      select 1
      from jsonb_array_elements(flow.plan -> 'screens') as item
      where item ->> 'key' = target_screen_key
    )
  then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;

  select item ->> 'taskId' into existing_task
  from jsonb_array_elements(
    case
      when jsonb_typeof(flow.plan -> 'handoffs') = 'array' then flow.plan -> 'handoffs'
      else '[]'::jsonb
    end
  ) as item
  where item ->> 'screenKey' = target_screen_key
  limit 1;

  if existing_task is not null then
    return jsonb_build_object('taskId', existing_task, 'claimed', false);
  end if;

  select screen.* into found
  from public.design_screens as screen
  where screen.room_id = flow.room_id
    and screen.deleted_at is null
    and screen.screen_key = target_screen_key;

  if found.id is null then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;

  task := public.create_design_screen_generate_task(found.id, null, target_instruction);

  update public.design_flows
  set plan = jsonb_set(
        flow.plan,
        '{handoffs}',
        case
          when jsonb_typeof(flow.plan -> 'handoffs') = 'array' then flow.plan -> 'handoffs'
          else '[]'::jsonb
        end || jsonb_build_array(jsonb_build_object('screenKey', target_screen_key, 'taskId', task ->> 'id')),
        true
      ),
      updated_at = now()
  where id = flow.id;

  return jsonb_build_object('taskId', task ->> 'id', 'claimed', true);
end;
$$;
revoke all on function public.start_design_flow_handoff(uuid, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.start_design_flow_handoff(uuid, text, text)
  to authenticated;
