-- Canvas prototype flows (spec 2026-12-12, Part 2a). A flow is a stored plan: which screens,
-- in what order, and which button leads where. Room participants read flows; editors change
-- them only through the security-definer functions below. Screens join a design flow by
-- design_screens.screen_key being one of the plan's keys in the same room.

create table public.design_flows (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 120),
  kind text not null check (kind in ('design', 'site')),
  star_id uuid references public.ai_tasks(id) on delete cascade,
  plan jsonb not null check (
    jsonb_typeof(plan) = 'object'
    and jsonb_typeof(plan -> 'screens') = 'array'
    and jsonb_typeof(plan -> 'links') = 'array'
    and jsonb_array_length(plan -> 'screens') <= 12
    and jsonb_array_length(plan -> 'links') <= 40
    and pg_column_size(plan) <= 65536
  ),
  plan_task_id uuid references public.ai_tasks(id) on delete set null,
  build_task_id uuid references public.ai_tasks(id) on delete set null,
  -- Plans over 6 screens build in two batches; this claims the second (side screens).
  side_build_task_id uuid references public.ai_tasks(id) on delete set null,
  status text not null check (status in ('planning', 'building', 'ready', 'failed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  check ((kind = 'site') = (star_id is not null))
);

create index design_flows_room_idx on public.design_flows (room_id, created_at) where deleted_at is null;
create index design_flows_star_idx on public.design_flows (star_id) where star_id is not null and deleted_at is null;

alter table public.design_flows enable row level security;
revoke all on table public.design_flows from public, anon, authenticated;
grant select on table public.design_flows to authenticated;
create policy "Participants can view flows"
on public.design_flows for select to authenticated
using (public.is_room_participant(room_id));

-- The plan call carries the open doc, which can be private: keep plan tasks (input and
-- result) to the person who asked, like Waly's other tasks.
alter policy "Waly tasks are private to their requester"
on public.ai_tasks to authenticated
using (kind::text not in ('waly_action', 'waly_doc', 'waly_drawing', 'design_flow_plan')
  or initiating_user_id = (select auth.uid()));

create function public.create_design_flow_plan(
  target_room_id uuid,
  target_device_id uuid,
  target_provider public.ai_provider,
  target_instruction text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  task jsonb;
  created_id uuid;
begin
  if auth.uid() is null or target_room_id is null or not public.can_edit_room(target_room_id) then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;
  task := public.create_ai_task(
    target_room_id,
    target_device_id,
    target_provider,
    'design_flow_plan',
    target_instruction,
    '{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}'::jsonb
  );
  insert into public.design_flows (room_id, name, kind, plan, plan_task_id, status)
  values (target_room_id, 'New flow', 'design', '{"screens":[],"links":[]}'::jsonb,
          (task ->> 'id')::uuid, 'planning')
  returning id into created_id;
  return jsonb_build_object('flowId', created_id, 'taskId', task ->> 'id');
end;
$$;
revoke all on function public.create_design_flow_plan(uuid, uuid, public.ai_provider, text)
  from public, anon, authenticated, service_role;
grant execute on function public.create_design_flow_plan(uuid, uuid, public.ai_provider, text)
  to authenticated;

-- Everything one status step needs, under the caller's own row security: the plan task is
-- visible only to its requester, so only they can move a flow out of 'planning'.
create function public.read_design_flow_state(target_flow_id uuid)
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
  tasks as (
    select task.id, task.instruction, task.result_json,
      case
        when task.status in ('queued', 'waiting_for_device', 'ready_to_run', 'running') then 'pending'
        when task.status = 'completed' then 'completed'
        else 'failed'
      end as task_state
    from public.ai_tasks as task, flow
    where task.id in (flow.plan_task_id, flow.build_task_id, flow.side_build_task_id)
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

-- The build claim. Holding the row lock, the first caller creates the batch's first screen and
-- its design_screen_generate task; every later call gets the same task back.
create function public.start_design_flow_build(
  target_flow_id uuid,
  target_batch text,
  target_name text,
  target_plan jsonb,
  target_screen_name text,
  target_instruction text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  flow public.design_flows;
  created public.design_screens;
  task jsonb;
begin
  if auth.uid() is null or target_batch is null or target_batch not in ('main', 'side') then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;

  select * into flow
  from public.design_flows
  where id = target_flow_id and deleted_at is null
  for update;

  if flow.id is null or flow.kind <> 'design' or not public.can_edit_room(flow.room_id) then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;

  if target_batch = 'main' and flow.build_task_id is not null then
    return jsonb_build_object('taskId', flow.build_task_id, 'claimed', false);
  end if;
  if target_batch = 'side' and flow.side_build_task_id is not null then
    return jsonb_build_object('taskId', flow.side_build_task_id, 'claimed', false);
  end if;

  if (target_batch = 'main' and flow.status <> 'planning')
    or (target_batch = 'side' and (flow.status <> 'building' or flow.build_task_id is null))
    or target_screen_name is null
    or char_length(btrim(target_screen_name)) not between 1 and 120
    or target_instruction is null
    or char_length(btrim(target_instruction)) = 0
  then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;

  if target_batch = 'main' and (
    target_name is null
    or char_length(btrim(target_name)) not between 1 and 120
    or jsonb_typeof(target_plan) is distinct from 'object'
    or jsonb_typeof(target_plan -> 'screens') is distinct from 'array'
    or jsonb_typeof(target_plan -> 'links') is distinct from 'array'
    or jsonb_array_length(target_plan -> 'screens') not between 1 and 12
  ) then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;

  created := public.create_design_screen(flow.room_id, btrim(target_screen_name));
  task := public.create_design_screen_generate_task(created.id, null, target_instruction);

  if target_batch = 'main' then
    update public.design_flows
    set name = btrim(target_name),
        plan = target_plan,
        build_task_id = (task ->> 'id')::uuid,
        status = 'building',
        updated_at = now()
    where id = flow.id;
  else
    update public.design_flows
    set side_build_task_id = (task ->> 'id')::uuid,
        updated_at = now()
    where id = flow.id;
  end if;

  return jsonb_build_object('taskId', task ->> 'id', 'claimed', true);
end;
$$;
revoke all on function public.start_design_flow_build(uuid, text, text, jsonb, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.start_design_flow_build(uuid, text, text, jsonb, text, text)
  to authenticated;

create function public.finish_design_flow(target_flow_id uuid, target_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  flow public.design_flows;
begin
  if auth.uid() is null or target_status is null or target_status not in ('ready', 'failed') then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;
  select * into flow
  from public.design_flows
  where id = target_flow_id and deleted_at is null
  for update;
  if flow.id is null or flow.kind <> 'design' or not public.can_edit_room(flow.room_id) then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;
  if flow.status = target_status then
    return;
  end if;
  if not (
    (flow.status = 'planning' and target_status = 'failed')
    or (flow.status = 'building' and target_status in ('ready', 'failed'))
  ) then
    raise exception 'invalid_design_flow_request' using errcode = 'P0001';
  end if;
  update public.design_flows
  set status = target_status, updated_at = now()
  where id = flow.id;
end;
$$;
revoke all on function public.finish_design_flow(uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.finish_design_flow(uuid, text) to authenticated;

-- Part 3: replaces one Star's site flows (at most 4 flows of 12 pages).
create function public.save_site_flows(
  target_room_id uuid,
  target_star_id uuid,
  target_flows jsonb
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  item jsonb;
  saved uuid[] := '{}';
  created_id uuid;
begin
  if auth.uid() is null
    or target_room_id is null
    or not public.can_edit_room(target_room_id)
    or not exists (
      select 1 from public.ai_tasks as task
      where task.id = target_star_id and task.room_id = target_room_id
    )
    or jsonb_typeof(target_flows) is distinct from 'array'
    or jsonb_array_length(target_flows) > 4
  then
    raise exception 'invalid_site_flows' using errcode = 'P0001';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(target_flows) as flow_item
    where jsonb_typeof(flow_item) is distinct from 'object'
      or jsonb_typeof(flow_item -> 'name') is distinct from 'string'
      or char_length(btrim(flow_item ->> 'name')) not between 1 and 120
      or jsonb_typeof(flow_item -> 'plan') is distinct from 'object'
      or jsonb_typeof(flow_item -> 'plan' -> 'screens') is distinct from 'array'
      or jsonb_typeof(flow_item -> 'plan' -> 'links') is distinct from 'array'
      or jsonb_array_length(flow_item -> 'plan' -> 'screens') not between 1 and 12
      or jsonb_array_length(flow_item -> 'plan' -> 'links') > 40
  ) then
    raise exception 'invalid_site_flows' using errcode = 'P0001';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('save_site_flows:' || target_star_id::text, 0)
  );

  update public.design_flows
  set deleted_at = now(), updated_at = now()
  where room_id = target_room_id
    and star_id = target_star_id
    and kind = 'site'
    and deleted_at is null;

  for item in select * from jsonb_array_elements(target_flows)
  loop
    insert into public.design_flows (room_id, name, kind, star_id, plan, status)
    values (target_room_id, btrim(item ->> 'name'), 'site', target_star_id, item -> 'plan', 'ready')
    returning id into created_id;
    saved := saved || created_id;
  end loop;

  return jsonb_build_object('status', 'saved', 'flowIds', to_jsonb(saved));
end;
$$;
revoke all on function public.save_site_flows(uuid, uuid, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.save_site_flows(uuid, uuid, jsonb) to authenticated;
