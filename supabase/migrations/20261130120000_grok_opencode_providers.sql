-- Grok and open-source (OpenCode) coding AIs are build-only providers.
-- New enum values are referenced only as text below (same-transaction safe).

alter type public.ai_provider add value if not exists 'grok';
alter type public.ai_provider add value if not exists 'opencode';

create or replace function public.upsert_provider_connections(
  target_device_id uuid,
  target_statuses jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  target_user_id uuid;
begin
  select device.user_id
  into target_user_id
  from public.execution_devices as device
  where device.id = target_device_id
    and device.status = 'active'
    and device.revoked_at is null
  for update;

  if target_user_id is null
    or target_statuses is null
    or jsonb_typeof(target_statuses) <> 'array'
    or jsonb_array_length(target_statuses) > 5
  then
    raise exception 'invalid_provider_connections' using errcode = 'P0001';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(target_statuses) as item
    where jsonb_typeof(item) <> 'object'
      or item ->> 'provider' is null
      or item ->> 'installation' is null
      or not item ? 'version'
      or item ->> 'authentication' is null
      or item ->> 'compatibility' is null
      or item ->> 'provider' not in ('codex', 'claude', 'deepseek', 'grok', 'opencode')
      or item ->> 'installation' not in (
        'not_installed', 'installing', 'installed',
        'update_required', 'failed'
      )
      or item ->> 'authentication' not in (
        'authenticated', 'signed_out', 'unknown'
      )
      or item ->> 'compatibility' not in (
        'supported', 'outdated', 'unavailable'
      )
      or (item ? 'models' and jsonb_typeof(item -> 'models') <> 'array')
      or (item ? 'defaultModel' and jsonb_typeof(item -> 'defaultModel') <> 'string')
  )
  or (
    select count(*) <> count(distinct item ->> 'provider')
    from jsonb_array_elements(target_statuses) as item
  )
  then
    raise exception 'invalid_provider_connections' using errcode = 'P0001';
  end if;

  insert into public.provider_connections (
    user_id,
    device_id,
    provider,
    installation,
    version,
    models,
    default_model,
    authentication,
    compatibility,
    last_seen_at
  )
  select
    target_user_id,
    target_device_id,
    (item ->> 'provider')::public.ai_provider,
    (item ->> 'installation')::public.provider_installation_status,
    item ->> 'version',
    coalesce(item -> 'models', '[]'::jsonb),
    item ->> 'defaultModel',
    (item ->> 'authentication')::public.provider_authentication_status,
    (item ->> 'compatibility')::public.provider_compatibility_status,
    now()
  from jsonb_array_elements(target_statuses) as item
  on conflict (device_id, provider) do update
  set provider = excluded.provider,
      installation = excluded.installation,
      version = excluded.version,
      models = excluded.models,
      default_model = excluded.default_model,
      authentication = excluded.authentication,
      compatibility = excluded.compatibility,
      last_seen_at = excluded.last_seen_at;
end;
$$;


create or replace function public.queue_build_task(
  target_room_id uuid,
  target_kind public.ai_task_kind,
  target_provider public.ai_provider,
  target_device_id uuid default null,
  target_model text default null,
  target_link jsonb default null,
  target_star_task_id uuid default null,
  target_source_message_id uuid default null,
  target_approval_id text default null,
  target_approval_decision text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  room_row public.rooms%rowtype;
  code_link public.project_code_links%rowtype;
  build_star public.build_stars%rowtype;
  source_message public.messages%rowtype;
  prior_job public.build_task_jobs%rowtype;
  build_task_id uuid := gen_random_uuid();
  linked_device_id uuid;
  star_id uuid := target_star_task_id;
  context jsonb;
begin
  select * into room_row from public.rooms where id = target_room_id;
  if actor is null or room_row.project_id is null
    or not public.can_edit_room(target_room_id)
    or target_kind is null or target_kind not in ('code_link', 'build_turn', 'build_approval')
    or target_provider is null or target_provider not in ('claude', 'codex', 'grok', 'opencode')
    or (target_model is not null and char_length(btrim(target_model)) not between 1 and 100)
  then
    raise exception 'invalid_build_task_request' using errcode = 'P0001';
  end if;

  -- Builds in different rooms of the same project share one code link.
  perform 1 from public.projects where id = room_row.project_id for update;

  if target_kind = 'code_link' then
    if target_link is null or jsonb_typeof(target_link) <> 'object' then
      raise exception 'invalid_build_task_request' using errcode = 'P0001';
    end if;

    case target_link ->> 'kind'
      when 'folder' then
        if (target_link - 'kind' - 'localSelectionId') <> '{}'::jsonb
          or coalesce(target_link ->> 'localSelectionId', '') !~ '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'
        then
          raise exception 'invalid_build_task_request' using errcode = 'P0001';
        end if;
      when 'github' then
        if (target_link - 'kind' - 'repository') <> '{}'::jsonb
          or char_length(coalesce(target_link ->> 'repository', '')) > 200
          or coalesce(target_link ->> 'repository', '') !~ '^[A-Za-z0-9_][A-Za-z0-9_.-]*/[A-Za-z0-9_][A-Za-z0-9_.-]*$'
        then
          raise exception 'invalid_build_task_request' using errcode = 'P0001';
        end if;
      when 'new_github' then
        if (target_link - 'kind' - 'repository') <> '{}'::jsonb
          or coalesce(target_link ->> 'repository', '') !~ '^[A-Za-z0-9_][A-Za-z0-9_.-]{0,99}$'
        then
          raise exception 'invalid_build_task_request' using errcode = 'P0001';
        end if;
      else
        raise exception 'invalid_build_task_request' using errcode = 'P0001';
    end case;

    if exists (select 1 from public.project_code_links where project_id = room_row.project_id)
      or exists (
        select 1 from public.build_task_jobs job
        join public.ai_tasks task on task.id = job.task_id
        where job.project_id = room_row.project_id and task.kind = 'code_link'
          and task.status in ('queued', 'waiting_for_device', 'ready_to_run', 'running')
      )
    then
      raise exception 'project_code_already_linked_or_linking' using errcode = 'P0001';
    end if;
    linked_device_id := target_device_id;
    context := jsonb_build_object('kind', 'code_link', 'projectId', room_row.project_id, 'target', target_link);
    star_id := null;
  else
    select * into code_link from public.project_code_links where project_id = room_row.project_id;
    if code_link.engine_project_id is null then
      raise exception 'project_code_link_required' using errcode = 'P0001';
    end if;
    linked_device_id := code_link.device_id;
    if target_device_id is not null and target_device_id <> linked_device_id then
      raise exception 'invalid_build_task_request' using errcode = 'P0001';
    end if;

    if star_id is not null then
      select build.* into build_star
      from public.build_stars build
      join public.room_stars star on star.task_id = build.star_task_id
      where star.room_id = target_room_id and build.project_id = room_row.project_id
        and build.star_task_id = star_id
      for update of build;
      if build_star.star_task_id is null then
        raise exception 'invalid_build_task_request' using errcode = 'P0001';
      end if;
    end if;

    if target_kind = 'build_turn' then
      select * into source_message from public.messages
      where id = target_source_message_id and room_id = target_room_id
        and author_type = 'human' and author_id = actor;
      if source_message.id is null or nullif(btrim(source_message.body), '') is null then
        raise exception 'invalid_build_task_request' using errcode = 'P0001';
      end if;

      select * into prior_job from public.build_task_jobs where source_message_id = source_message.id;
      if prior_job.task_id is not null then
        if star_id is not null and prior_job.star_task_id <> star_id then
          raise exception 'invalid_build_task_request' using errcode = 'P0001';
        end if;
        return prior_job.task_id;
      end if;

      if exists (select 1 from public.ai_tasks
        where id = build_star.active_build_task_id
          and status in ('queued', 'waiting_for_device', 'ready_to_run', 'running'))
      then
        raise exception 'build_star_busy' using errcode = 'P0001';
      end if;

      star_id := coalesce(star_id, build_task_id);
      context := jsonb_build_object('kind', 'build_turn', 'starTaskId', star_id,
        'sourceMessageId', source_message.id, 'projectId', room_row.project_id,
        'engineProjectId', code_link.engine_project_id, 'text', left(source_message.body, 20000));
    else
      if target_approval_id is null or target_approval_decision is null
        or target_approval_decision not in ('accept', 'decline')
        or not exists (select 1 from public.ai_tasks
          where id = build_star.active_build_task_id and status = 'running')
        or build_star.pending_approval ->> 'id' is distinct from target_approval_id
      then
        raise exception 'build_approval_stale' using errcode = 'P0001';
      end if;

      select job.* into prior_job
      from public.build_task_jobs job
      join public.ai_tasks task on task.id = job.task_id
      where job.star_task_id = star_id and job.approval_id = target_approval_id
        and task.status not in ('failed', 'cancelled', 'needs_review')
      order by task.created_at desc limit 1;
      if prior_job.task_id is not null then
        if prior_job.payload ->> 'decision' is distinct from target_approval_decision then
          raise exception 'build_approval_stale' using errcode = 'P0001';
        end if;
        return prior_job.task_id;
      end if;
      context := jsonb_build_object('kind', 'build_approval', 'starTaskId', star_id,
        'projectId', room_row.project_id, 'requestId', target_approval_id, 'decision', target_approval_decision);
    end if;
  end if;

  if not exists (
    select 1 from public.execution_devices device
    join public.provider_connections provider on provider.device_id = device.id
    where device.id = linked_device_id and device.user_id = actor
      and device.status = 'active' and device.revoked_at is null
      and provider.user_id = actor and provider.provider = target_provider
      and provider.installation = 'installed' and provider.authentication = 'authenticated'
      and provider.compatibility = 'supported'
  ) then
    raise exception 'invalid_build_task_request' using errcode = 'P0001';
  end if;

  insert into public.ai_tasks (
    id, initiating_user_id, workspace_id, room_id, device_id, provider, kind, status, instruction, model, source_message_id, context_manifest_json
  ) values (
    build_task_id, actor, room_row.workspace_id, target_room_id, linked_device_id, target_provider,
    target_kind, 'queued', 'Build mode task', target_model, source_message.id,
    '{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}'::jsonb
  );
  if target_kind = 'build_turn' then
    if star_id = build_task_id then
      insert into public.room_stars(room_id, task_id, title)
      values (target_room_id, star_id, left(btrim(source_message.body), 120));
      insert into public.build_stars(star_task_id, project_id, engine_thread_id, active_build_task_id)
      values (star_id, room_row.project_id, star_id::text, build_task_id);
    else
      update public.build_stars
      set active_build_task_id = build_task_id, status = 'working', pending_approval = null,
        last_step = null, changed_files = '[]'::jsonb, reply = null, engine_offline = false, updated_at = now()
      where star_task_id = star_id;
      insert into public.room_star_followups(room_id, star_task_id, message_id)
      values (target_room_id, star_id, source_message.id)
      on conflict do nothing;
    end if;
  end if;
  insert into public.build_task_jobs(task_id, project_id, star_task_id, source_message_id, approval_id, payload)
  values (build_task_id, room_row.project_id, star_id, source_message.id,
    case when target_kind = 'build_approval' then target_approval_id end, context);
  return build_task_id;
end;
$$;

alter table public.execution_devices
  add column preferred_build_provider public.ai_provider null,
  add column preferred_build_model text null
    check (preferred_build_model is null or char_length(btrim(preferred_build_model)) between 1 and 200),
  add constraint execution_devices_preferred_build_provider_check
    check (preferred_build_provider is null
      or preferred_build_provider::text in ('claude', 'codex', 'grok', 'opencode'));

create function public.set_build_preference(
  actor_user_id uuid,
  target_provider public.ai_provider,
  target_model text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  device_row_id uuid;
begin
  select device.id into device_row_id
  from public.execution_devices as device
  where device.user_id = actor_user_id
    and device.status = 'active'
    and device.revoked_at is null
  order by device.last_seen_at desc nulls last, device.created_at desc
  limit 1
  for update;

  if device_row_id is null then
    raise exception 'no_active_device' using errcode = 'P0001';
  end if;

  update public.execution_devices
  set preferred_build_provider = target_provider,
      preferred_build_model = case when target_provider is null then null else target_model end
  where id = device_row_id;
end;
$$;

revoke all on function public.set_build_preference(uuid, public.ai_provider, text)
  from public, anon, authenticated;
grant execute on function public.set_build_preference(uuid, public.ai_provider, text)
  to service_role;

create function public.list_ai_connections(actor_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  device_row public.execution_devices%rowtype;
begin
  select device.* into device_row
  from public.execution_devices as device
  where device.user_id = actor_user_id
    and device.status = 'active'
    and device.revoked_at is null
  order by device.last_seen_at desc nulls last, device.created_at desc
  limit 1;

  if device_row.id is null then
    return jsonb_build_object(
      'deviceId', null,
      'deviceName', null,
      'preferredProvider', null,
      'preferredModel', null,
      'providers', '[]'::jsonb
    );
  end if;

  return jsonb_build_object(
    'deviceId', device_row.id,
    'deviceName', device_row.name,
    'preferredProvider', device_row.preferred_build_provider::text,
    'preferredModel', device_row.preferred_build_model,
    'providers', coalesce((
      select jsonb_agg(jsonb_build_object(
        'provider', connection.provider::text,
        'installation', connection.installation::text,
        'authentication', connection.authentication::text,
        'compatibility', connection.compatibility::text,
        'version', connection.version,
        'models', connection.models,
        'defaultModel', connection.default_model
      ) order by connection.provider::text)
      from public.provider_connections as connection
      where connection.device_id = device_row.id
        and connection.user_id = actor_user_id
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.list_ai_connections(uuid)
  from public, anon, authenticated;
grant execute on function public.list_ai_connections(uuid)
  to service_role;
