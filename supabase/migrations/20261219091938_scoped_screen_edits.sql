-- Keep images off the room-readable generation log. Queue and attach in one
-- transaction so a worker cannot claim an edit without its selection.
create table public.design_screen_edit_contexts (
  task_id uuid primary key references public.design_screen_generations(task_id) on delete cascade,
  selection jsonb not null
);
alter table public.design_screen_edit_contexts enable row level security;
revoke all on table public.design_screen_edit_contexts from public, anon, authenticated, service_role;

-- Recover screens stranded by terminal tasks before this migration. Do not clear
-- a lock owned by a newer generation.
update public.design_screens s set updating = false, updated_at = now()
where s.updating
  and exists (
    select 1 from public.design_screen_generations g join public.ai_tasks t on t.id = g.task_id
    where g.screen_id = s.id and t.status in
      ('completed', 'failed', 'cancelled', 'needs_review', 'needs_reauthentication', 'usage_limit_reached')
  )
  and not exists (
    select 1 from public.design_screen_generations g join public.ai_tasks t on t.id = g.task_id
    where g.screen_id = s.id and t.status in ('queued','waiting_for_device','ready_to_run','running')
  );

create function public.create_design_screen_edit_task(
  target_screen_id uuid, target_provider public.ai_provider, target_instruction text,
  target_model text, target_edit_context jsonb
) returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  queued jsonb;
begin
  perform 1 from public.design_screens s
  where s.id = target_screen_id and s.deleted_at is null
    and s.current_version_id is not null and not s.updating
    and public.can_edit_room(s.room_id)
    and (target_edit_context->>'versionId' is null
      or s.current_version_id = (target_edit_context->>'versionId')::uuid)
  for update;
  if not found or jsonb_typeof(target_edit_context) is distinct from 'object'
    or octet_length(target_edit_context::text) > 155648 then
    raise exception 'invalid_screen_edit';
  end if;

  queued := public.create_design_screen_generate_task(
    target_screen_id, target_provider, target_instruction, target_model
  );
  insert into public.design_screen_edit_contexts(task_id, selection)
  select id, target_edit_context from public.ai_tasks
  where id = (queued->>'id')::uuid and initiating_user_id = auth.uid();
  if not found then raise exception 'screen_edit_conflict'; end if;
  return queued;
end;
$$;
revoke all on function public.create_design_screen_edit_task(uuid, public.ai_provider, text, text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.create_design_screen_edit_task(uuid, public.ai_provider, text, text, jsonb)
  to authenticated;

-- Extend the design layer of the hydration chain, retaining authorization,
-- the pinned base (including stale candidates), and the 512 KiB limit.
create or replace function public.hydrate_authorized_room_context_pre_user_flow_assist(
  target_task_id uuid,
  target_attempt_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  hydrated_result jsonb;
  hydrated_context jsonb;
  profile_context jsonb;
  screen_context jsonb;
  target_device_id uuid;
begin
  hydrated_result := public.hydrate_authorized_room_context_pre_design(
    target_task_id,
    target_attempt_id
  );

  if hydrated_result ->> 'status' <> 'ready'
    or hydrated_result #>> '{context,kind}' <> 'design_screen_generate'
  then
    return hydrated_result;
  end if;

  select case
      when version.id is null then null
      else jsonb_build_object(
        'versionId', version.id,
        'profile', version.profile_json,
        'tokenCss', version.token_css
      )
    end
  into profile_context
  from public.design_screen_generations as generation
  left join public.design_system_profile_versions as version
    on version.id = generation.profile_version_id
  where generation.task_id = target_task_id;

  select jsonb_build_object(
    'screenId', screen.id,
    'flowNodeId', screen.flow_node_id,
    'baseVersionId', generation.base_version_id,
    'currentVersion', case
      when version.id is null then null
      else jsonb_build_object(
        'id', version.id,
        'sourceKind', version.source_kind,
        'files', version.files,
        'entry', version.entry,
        'markup', version.markup,
        'styles', version.styles,
        'actions', version.actions_json
      ) || case when screen.screen_key is null then '{}'::jsonb
        else jsonb_build_object('screenKey', screen.screen_key) end
    end
  ) || case when edit.selection is null then '{}'::jsonb
    else jsonb_build_object('editContext', edit.selection) end
  into screen_context
  from public.design_screen_generations as generation
  left join public.design_screen_edit_contexts as edit on edit.task_id = generation.task_id
  join public.design_screens as screen on screen.id = generation.screen_id
  left join public.design_screen_versions as version
    on version.id = generation.base_version_id
  where generation.task_id = target_task_id;

  hydrated_context := hydrated_result -> 'context';
  hydrated_context := hydrated_context
    || jsonb_build_object(
      'designProfile', profile_context,
      'designScreen', screen_context
    );

  if octet_length(hydrated_context::text) > 524288 then
    select task.device_id into target_device_id
    from public.ai_tasks as task
    where task.id = target_task_id;

    perform public.settle_ai_task(
      target_task_id,
      target_device_id,
      target_attempt_id,
      'fail',
      'unknown',
      'Hydrated AI task context exceeds 512 KiB.',
      null,
      false
    );
    return jsonb_build_object(
      'status', 'rejected',
      'reason', 'context_too_large'
    );
  end if;

  return jsonb_set(hydrated_result, '{context}', hydrated_context);
end;
$$;


-- Validate against the immutable base. NULL means an unsupported or stale
-- result, including markup-only batches from older connectors.
create function public.patched_canvas_files(base public.design_screen_versions, payload jsonb)
returns jsonb language plpgsql immutable set search_path = ''
as $$
declare
  files jsonb := base.files;
  patch jsonb;
  path text;
  original text;
  needle text;
  pos integer;
begin
  if payload->>'baseVersionId' is distinct from base.id::text
    or jsonb_typeof(payload->'screens') is distinct from 'array'
    or jsonb_typeof(payload->'edits') is distinct from 'array' then
    return null;
  end if;
  if jsonb_array_length(payload->'screens') <> 1
    or jsonb_typeof(payload#>'{screens,0,markup}') is distinct from 'string'
    or jsonb_typeof(payload#>'{screens,0,actions}') is distinct from 'array'
    or jsonb_array_length(payload->'edits') not between 1 and 32 then
    return null;
  end if;
  for patch in select value from jsonb_array_elements(payload->'edits') loop
    path := patch->>'path';
    original := files->>path;
    needle := patch->>'before';
    pos := strpos(original, needle);
    if coalesce(pos, 0) = 0 or needle = '' or needle = original
      or strpos(substr(original, pos + 1), needle) > 0
      or jsonb_typeof(patch->'after') is distinct from 'string' then
      return null;
    end if;
    files := jsonb_set(files, array[path],
      to_jsonb(overlay(original placing (patch->>'after') from pos for length(needle))));
  end loop;
  if public.canvas_screen_files_valid(files, base.entry) and pg_column_size(files) <= 262144 then
    return files;
  end if;
  return null;
end;
$$;
revoke all on function public.patched_canvas_files(public.design_screen_versions, jsonb)
  from public, anon, authenticated, service_role;

-- The later intent migration adds request_type. Read it via JSON so this
-- migration also runs independently. Untyped edits (including web requests
-- without circles) retain the connector's patch-only fallback.
create function public.design_generation_uses_patch(g public.design_screen_generations)
returns boolean language sql stable set search_path = ''
as $$
  select g.base_version_id is not null
    and coalesce(to_jsonb(g)->>'request_type', 'edit_scoped') = 'edit_scoped';
$$;
revoke all on function public.design_generation_uses_patch(public.design_screen_generations)
  from public, anon, authenticated, service_role;

-- Keep the ordinary settlement fingerprint, lease checks and replay behavior
-- (202608130003). Reject unsupported edits BEFORE committing the transition.
create or replace function public.settle_ai_task(
  target_task_id uuid,
  target_device_id uuid,
  target_attempt_id uuid,
  target_operation public.ai_task_settle_operation,
  target_code public.task_error_code,
  target_message text,
  target_result jsonb,
  target_partial boolean
)
returns public.ai_task_status
language plpgsql
security definer
set search_path = ''
as $$
declare
  active_device_id uuid;
  current_task public.ai_tasks%rowtype;
  current_attempt public.ai_task_attempts%rowtype;
  canonical_json jsonb;
  canonical_fingerprint bytea;
  target_status public.ai_task_status;
  result_valid boolean := true;
  result_error_message text;
  reply_payload jsonb;
  reply_response text;
  reply_proposed_action jsonb;
  reply_cited_message_ids uuid[];
  reply_cited_evidence_ids uuid[];
  reply_assumptions text[];
  reply_suggested_next_questions text[];
  manifest_authorized_ids uuid[];
begin
  canonical_json := jsonb_build_object(
    'operation', target_operation,
    'code', target_code,
    'message', target_message,
    'result', target_result,
    'partial', target_partial
  );
  canonical_fingerprint := extensions.digest(
    convert_to(canonical_json::text, 'utf8'),
    'sha256'
  );

  select device.id
  into active_device_id
  from public.execution_devices as device
  where device.id = target_device_id
    and device.status = 'active'
    and device.revoked_at is null
  for update;

  select task.*
  into current_task
  from public.ai_tasks as task
  where task.id = target_task_id
  for update;

  select attempt.*
  into current_attempt
  from public.ai_task_attempts as attempt
  where attempt.id = target_attempt_id
    and attempt.task_id = target_task_id
  for update;

  if active_device_id is null
    or current_task.id is null
    or current_attempt.id is null
    or current_task.device_id <> target_device_id
    or current_attempt.device_id <> target_device_id
  then
    raise exception 'stale_ai_task_attempt' using errcode = 'P0001';
  end if;

  if current_attempt.settled_at is not null then
    if current_attempt.settle_operation = target_operation
      and current_attempt.settle_fingerprint = canonical_fingerprint
    then
      return current_attempt.outcome;
    end if;

    raise exception 'conflicting_ai_task_settlement' using errcode = 'P0001';
  end if;

  if current_task.status <> 'running'
    or current_attempt.lease_expires_at <= now()
  then
    raise exception 'stale_ai_task_attempt' using errcode = 'P0001';
  end if;

  if target_operation = 'complete' then
    target_status := 'completed';
  elsif target_operation = 'fail' then
    target_status := (
      case target_code
        when 'authentication_required' then 'needs_reauthentication'
        when 'usage_limit_reached' then 'usage_limit_reached'
        when 'malformed_output' then 'needs_review'
        when 'execution_abandoned' then 'needs_review'
        when 'cancelled' then 'cancelled'
        else 'failed'
      end
    )::public.ai_task_status;
  else
    raise exception 'invalid_ai_task_settlement' using errcode = 'P0001';
  end if;

  -- Room-reply completion is the only path that produces a Product Agent
  -- message. Validate the payload against the frozen manifest. Validation
  -- failure is NOT raised: raising left the attempt unsettled and the task
  -- stranded in `running` until the lease reaper (the gateway's complete
  -- handler has no path to re-settle a rejected room reply). Instead an invalid
  -- or partial completion settles terminally to needs_review with the same
  -- malformed_output error the fail path already uses, and posts no message, so
  -- the gateway sees an ordinary terminal settlement. A partial result never
  -- yields a message.
  if current_task.kind = 'room_reply'
    and target_operation = 'complete'
  then
    if target_partial
      or target_result is null
      or jsonb_typeof(target_result) <> 'object'
      or jsonb_typeof(target_result -> 'payload') <> 'object'
    then
      result_valid := false;
    else
      reply_payload := target_result -> 'payload';
      reply_response := reply_payload ->> 'response';
      reply_proposed_action := public.settlement_room_proposed_action(
        reply_payload -> 'proposedAction',
        current_task.room_id,
        current_task.agent_kind,
        current_task.context_manifest_json
      );

      if reply_response is null
        or char_length(
          regexp_replace(
            reply_response,
            '^[[:space:]]+|[[:space:]]+$',
            '',
            'g'
          )
        ) not between 1 and 20000
        or jsonb_typeof(reply_payload -> 'citedMessageIds') <> 'array'
        or jsonb_typeof(reply_payload -> 'citedEvidenceIds') <> 'array'
        or jsonb_typeof(reply_payload -> 'assumptions') <> 'array'
        or jsonb_typeof(reply_payload -> 'suggestedNextQuestions') <> 'array'
        or jsonb_array_length(reply_payload -> 'citedMessageIds') > 100
        or jsonb_array_length(reply_payload -> 'citedEvidenceIds') > 100
        or jsonb_array_length(reply_payload -> 'assumptions') > 20
        or jsonb_array_length(reply_payload -> 'suggestedNextQuestions') > 5
      then
        result_valid := false;
      else
        begin
          select coalesce(array_agg(value::uuid), '{}'::uuid[])
          into reply_cited_message_ids
          from jsonb_array_elements_text(
            reply_payload -> 'citedMessageIds'
          ) as value;

          select coalesce(array_agg(value::uuid), '{}'::uuid[])
          into reply_cited_evidence_ids
          from jsonb_array_elements_text(
            reply_payload -> 'citedEvidenceIds'
          ) as value;
        exception
          when invalid_text_representation then
            result_valid := false;
        end;

        if result_valid then
          select coalesce(array_agg(value), '{}'::text[])
          into reply_assumptions
          from jsonb_array_elements_text(
            reply_payload -> 'assumptions'
          ) as value;

          select coalesce(array_agg(value), '{}'::text[])
          into reply_suggested_next_questions
          from jsonb_array_elements_text(
            reply_payload -> 'suggestedNextQuestions'
          ) as value;

          if exists (
            select 1
            from unnest(reply_assumptions) as value
            where char_length(
              regexp_replace(value, '^[[:space:]]+|[[:space:]]+$', '', 'g')
            ) not between 1 and 2000
          ) or exists (
            select 1
            from unnest(reply_suggested_next_questions) as value
            where char_length(
              regexp_replace(value, '^[[:space:]]+|[[:space:]]+$', '', 'g')
            ) not between 1 and 2000
          ) then
            result_valid := false;
          end if;
        end if;

        if result_valid then
          -- Citations must be a subset of the frozen manifest: the agent cannot
          -- cite anything the task was not authorized to read.
          -- The reply schema has only message and evidence citation arrays,
          -- while frozen context also contains attachments and decisions. Both
          -- citation arrays therefore authorize against the complete frozen
          -- manifest, matching the connector's citesOnlyAuthorizedIds rule.
          select coalesce(array_agg(distinct value::uuid), '{}'::uuid[])
          into manifest_authorized_ids
          from jsonb_array_elements_text(
            coalesce(
              current_task.context_manifest_json -> 'messageIds',
              '[]'::jsonb
            )
            || coalesce(
              current_task.context_manifest_json -> 'evidenceIds',
              '[]'::jsonb
            )
            || coalesce(
              current_task.context_manifest_json -> 'attachmentIds',
              '[]'::jsonb
            )
            || coalesce(
              current_task.context_manifest_json -> 'decisionIds',
              '[]'::jsonb
            )
          ) as value;

          if not (reply_cited_message_ids <@ manifest_authorized_ids)
            or not (reply_cited_evidence_ids <@ manifest_authorized_ids)
          then
            result_valid := false;
          end if;
        end if;
      end if;
    end if;

    if not result_valid then
      target_status := 'needs_review';
      result_error_message :=
        'The Product Agent reply failed validation and was not posted.';
    end if;
  end if;

  if current_task.kind = 'design_screen_generate' and target_operation = 'complete'
    and exists (
      select 1 from public.design_screen_generations g
      join public.design_screen_versions v on v.id = g.base_version_id
      where g.task_id = target_task_id and v.source_kind <> 'legacy'
        and public.design_generation_uses_patch(g)
        and (target_partial or public.patched_canvas_files(v, target_result->'payload') is null)
    )
  then
    target_status := 'failed';
    target_result := null;
    result_valid := false;
    result_error_message := 'The edit did not match the saved screen. Update your connector and try again.';
  end if;

  perform public.transition_ai_task(
    target_task_id,
    target_status,
    'running'
  );

  update public.ai_tasks
  set result_json = case
        when target_operation = 'complete' or target_partial
          then target_result
        else null
      end,
      error_code = case
        when target_operation = 'fail' then target_code
        when not result_valid then 'malformed_output'::public.task_error_code
        else null
      end,
      error_message = case
        when target_operation = 'fail' then target_message
        when not result_valid then result_error_message
        else null
      end,
      cancelled_at = case
        when target_status = 'cancelled' then now()
        else cancelled_at
      end,
      updated_at = now()
  where id = target_task_id;

  -- Insert the one Product Agent message. `on conflict (ai_task_id) do nothing`
  -- makes a task back at most one message even if this path is somehow reached
  -- twice; the settled-fingerprint replay above already returns before here on
  -- an identical retry, so the common idempotent case never re-inserts at all.
  if current_task.kind = 'room_reply'
    and target_operation = 'complete'
    and result_valid
  then
    insert into public.messages (
      room_id,
      client_id,
      author_type,
      author_id,
      initiated_by,
      ai_task_id,
      provider,
      body,
      cited_message_ids,
      cited_evidence_ids,
      assumptions,
      suggested_next_questions,
      proposed_action
    )
    values (
      current_task.room_id,
      current_task.id,
      'product_agent',
      null,
      current_task.initiating_user_id,
      current_task.id,
      current_task.provider,
      target_result -> 'payload' ->> 'response',
      reply_cited_message_ids,
      reply_cited_evidence_ids,
      reply_assumptions,
      reply_suggested_next_questions,
      reply_proposed_action
    )
    on conflict (ai_task_id) do nothing;
  end if;

  update public.ai_task_attempts
  set settled_at = now(),
      outcome = target_status,
      settle_operation = target_operation,
      settle_fingerprint = canonical_fingerprint
  where id = target_attempt_id;

  return target_status;
end;
$$;


-- The insert runs only after settlement validation. Preserve the version's
-- storage format inside the existing compare-and-swap promotion path.
create function public.apply_screen_file_edits() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  base public.design_screen_versions;
begin
  select v.* into base from public.design_screen_versions v
  join public.design_screen_generations g on g.base_version_id = v.id and g.screen_id = v.screen_id
  where v.id = new.base_version_id and v.screen_id = new.screen_id
    and g.task_id = new.originating_task_id and public.design_generation_uses_patch(g);
  if base.source_kind <> 'legacy' then
    new.source_kind := base.source_kind;
    new.entry := base.entry;
    new.links := base.links;
    new.markup := base.markup;
    new.styles := base.styles;
    new.actions_json := base.actions_json;
    select public.patched_canvas_files(base, t.result_json->'payload') into new.files
    from public.ai_tasks t where t.id = new.originating_task_id;
  end if;
  return new;
end;
$$;
revoke all on function public.apply_screen_file_edits() from public, anon, authenticated, service_role;
create trigger apply_screen_file_edits before insert on public.design_screen_versions
for each row when (new.originating_task_id is not null and new.base_version_id is not null)
execute function public.apply_screen_file_edits();

-- Completion can produce no version (empty batch, partial output, etc.).
-- Release the lock on the terminal transition, independently of materialization.
create function public.release_design_screen_generation() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  update public.design_screens s set updating = false, updated_at = now()
    from public.design_screen_generations g
    where g.task_id = new.id and s.id = g.screen_id and s.updating
      and not exists (
        select 1 from public.design_screen_generations other
        join public.ai_tasks active on active.id = other.task_id
        where other.screen_id = s.id and active.id <> new.id
          and active.status in ('queued','waiting_for_device','ready_to_run','running')
      );
  return new;
end;
$$;
revoke all on function public.release_design_screen_generation() from public, anon, authenticated, service_role;
create trigger release_design_screen_generation after update of status on public.ai_tasks
for each row when (new.kind = 'design_screen_generate' and old.status is distinct from new.status
  and new.status in ('completed', 'failed', 'cancelled', 'needs_review', 'needs_reauthentication', 'usage_limit_reached'))
execute function public.release_design_screen_generation();

-- Extend 20261107000002 to reuse file-backed siblings without touching
-- their code, layout, name or form factor.
create or replace function public.materialize_design_screen_generate()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  payload jsonb;
  screens jsonb;
  generation public.design_screen_generations;
  room_workspace_id uuid;
  elem jsonb;
  idx integer := 0;
  screen_key_val text;
  form_factor_val text;
  target_screen public.design_screens;
  base_version uuid;
  next_canvas_x double precision;
  version public.design_screen_versions;
  layout_elem jsonb;
  layout_key_val text;
  layout_name_val text;
  layout_shell_markup_val text;
  layout_shell_styles_val text;
  layout_actions_val jsonb;
  target_layout public.design_layouts;
  layout_version public.design_layout_versions;
  layout_id_val uuid;
begin
  if new.kind <> 'design_screen_generate'
    or new.status <> 'completed'
    or new.result_json is null
    or coalesce(new.result_json ->> 'partial', 'false') <> 'false'
  then
    return new;
  end if;

  select * into generation
  from public.design_screen_generations
  where task_id = new.id;

  if generation.task_id is null then
    return new;
  end if;

  -- Double-materialization guard: a task that already produced any version
  -- (from a prior trigger run) never re-runs, batch or not.
  if exists (
    select 1
    from public.design_screen_versions
    where originating_task_id = new.id
  ) then
    return new;
  end if;

  payload := new.result_json -> 'payload';
  if payload is null or jsonb_typeof(payload) <> 'object' then
    return new;
  end if;

  if jsonb_typeof(payload -> 'screens') = 'array' then
    screens := payload -> 'screens';
  else
    -- Legacy single-screen shape: no `screens` array, the payload itself is
    -- the one screen. Wrap it as a one-element batch so the rest of the
    -- function is shape-agnostic.
    if jsonb_typeof(payload -> 'markup') <> 'string'
      or jsonb_typeof(payload -> 'actions') <> 'array'
    then
      return new;
    end if;
    screens := jsonb_build_array(payload);
  end if;

  if jsonb_typeof(screens) <> 'array' or jsonb_array_length(screens) = 0 then
    return new;
  end if;

  select room.workspace_id into room_workspace_id
  from public.rooms as room
  where room.id = generation.room_id;

  for elem in select * from jsonb_array_elements(screens)
  loop
    if jsonb_typeof(elem) <> 'object'
      or jsonb_typeof(elem -> 'markup') <> 'string'
      or jsonb_typeof(elem -> 'actions') <> 'array'
    then
      idx := idx + 1;
      continue;
    end if;

    screen_key_val := elem ->> 'screenKey';
    -- Only a recognized form factor is honored; anything else is ignored so the
    -- existing value (or the column default) stands.
    form_factor_val := case
      when elem ->> 'formFactor' in ('mobile', 'tablet', 'desktop')
        then elem ->> 'formFactor'
      else null
    end;
    target_screen := null;

    if idx = 0 then
      -- The task's originating screen keeps working exactly as before,
      -- regardless of what key it names itself.
      select * into target_screen
      from public.design_screens
      where id = generation.screen_id;
    elsif screen_key_val is not null then
      select * into target_screen
      from public.design_screens
      where room_id = generation.room_id
        and screen_key = screen_key_val
        and deleted_at is null;
    end if;

    -- Later items are key lookups, not edits against a pinned source.
    -- Keep the existing Canvas screen as the navigation target.
    if idx > 0 and exists (
      select 1 from public.design_screen_versions v
      where v.id = target_screen.current_version_id and v.source_kind <> 'legacy'
    ) then
      idx := idx + 1;
      continue;
    end if;

    if target_screen.id is null then
      select coalesce(max(screen.canvas_x), 0) + 460 into next_canvas_x
      from public.design_screens as screen
      where screen.room_id = generation.room_id
        and screen.deleted_at is null;

      insert into public.design_screens (
        room_id,
        workspace_id,
        name,
        screen_key,
        form_factor,
        canvas_x,
        canvas_y,
        created_by
      ) values (
        generation.room_id,
        room_workspace_id,
        coalesce(
          nullif(btrim(elem ->> 'name'), ''),
          nullif(initcap(replace(screen_key_val, '-', ' ')), ''),
          'Screen ' || (idx + 1)::text
        ),
        screen_key_val,
        coalesce(form_factor_val, 'desktop'),
        coalesce(next_canvas_x, 0),
        0,
        new.initiating_user_id
      )
      returning * into target_screen;
    elsif screen_key_val is not null
      and target_screen.screen_key is null
    then
      -- Policy A: the screen being generated claims the key it declares. If a
      -- different live screen currently holds it, that incumbent yields --
      -- its key is nulled -- so the actively generated screen is addressable
      -- by the name it declares instead of being silently orphaned. This
      -- never leaves two live screens sharing one key.
      update public.design_screens
      set screen_key = null
      where room_id = generation.room_id
        and screen_key = screen_key_val
        and deleted_at is null
        and id <> target_screen.id;

      update public.design_screens
      set screen_key = screen_key_val
      where id = target_screen.id
        and screen_key is null;
      target_screen.screen_key := screen_key_val;
    end if;

    -- The frame follows the current design: a declared form factor updates the
    -- existing screen; an absent one leaves it as-is.
    if form_factor_val is not null then
      update public.design_screens
      set form_factor = form_factor_val
      where id = target_screen.id;
    end if;

    -- Layout fan-out: compute layout_id_val from the element's optional
    -- "layout" field before writing the screen's own version.
    layout_id_val := null;
    layout_elem := elem -> 'layout';

    if jsonb_typeof(layout_elem) = 'object' then
      if jsonb_typeof(layout_elem -> 'reuse') = 'object' then
        layout_key_val := layout_elem -> 'reuse' ->> 'layoutKey';
        if layout_key_val is not null then
          select layout.id into layout_id_val
          from public.design_layouts as layout
          where layout.room_id = generation.room_id
            and layout.layout_key = layout_key_val
            and layout.deleted_at is null;
        end if;
      elsif jsonb_typeof(layout_elem -> 'create') = 'object' then
        layout_shell_markup_val := layout_elem -> 'create' ->> 'shellMarkup';

        if layout_shell_markup_val is not null
          and layout_shell_markup_val ~ 'data-meld-slot'
        then
          layout_key_val := layout_elem -> 'create' ->> 'layoutKey';
          layout_shell_styles_val := coalesce(layout_elem -> 'create' ->> 'shellStyles', '');
          layout_actions_val := coalesce(layout_elem -> 'create' -> 'actions', '[]'::jsonb);
          layout_name_val := coalesce(
            nullif(btrim(layout_elem -> 'create' ->> 'name'), ''),
            nullif(initcap(replace(layout_key_val, '-', ' ')), ''),
            'Layout'
          );

          target_layout := null;

          -- Resolve-or-create purely by key, mirroring the idx>0 screen
          -- branch: a layout is identified by its key, so there is never a
          -- competing live holder to displace.
          if layout_key_val is not null then
            select * into target_layout
            from public.design_layouts as layout
            where layout.room_id = generation.room_id
              and layout.layout_key = layout_key_val
              and layout.deleted_at is null;
          end if;

          if target_layout.id is null then
            insert into public.design_layouts (
              room_id,
              workspace_id,
              layout_key,
              name,
              created_by
            ) values (
              generation.room_id,
              room_workspace_id,
              layout_key_val,
              layout_name_val,
              new.initiating_user_id
            )
            returning * into target_layout;
          end if;

          layout_version := public.insert_and_promote_layout_version(
            target_layout.id,
            layout_shell_markup_val,
            layout_shell_styles_val,
            layout_actions_val,
            target_layout.current_version_id,
            generation.profile_version_id,
            new.id,
            new.initiating_user_id
          );

          layout_id_val := target_layout.id;
        end if;
      end if;
    end if;

    base_version := case
      when idx = 0 then generation.base_version_id
      else target_screen.current_version_id
    end;

    version := public.insert_and_promote_screen_version(
      target_screen.id,
      elem ->> 'markup',
      coalesce(elem ->> 'styles', ''),
      elem ->> 'script',
      elem -> 'actions',
      base_version,
      generation.profile_version_id,
      new.id,
      new.initiating_user_id
    );

    if layout_id_val is not null then
      update public.design_screens
      set layout_id = layout_id_val
      where id = target_screen.id;
    end if;

    -- The model's declared name only ever overwrites the default
    -- placeholder -- a hand-typed name or a flow-seeded name is left alone.
    -- This runs for every branch above (idx=0 target, existing sibling
    -- matched by key, and a freshly inserted sibling) since target_screen.id
    -- is resolved by this point regardless of which branch produced it.
    update public.design_screens
    set name = nullif(btrim(elem ->> 'name'), '')
    where id = target_screen.id
      and btrim(name) = 'Screen'
      and nullif(btrim(elem ->> 'name'), '') is not null;

    perform public.append_design_screen_event(
      generation.room_id,
      target_screen.id,
      'version_created',
      null,
      new.id,
      version.id,
      new.initiating_user_id
    );
    perform public.append_design_screen_event(
      generation.room_id,
      target_screen.id,
      case
        when version.promoted then 'version_promoted'
        else 'stale_candidate'
      end::public.design_event_kind,
      null,
      new.id,
      version.id,
      new.initiating_user_id
    );

    idx := idx + 1;
  end loop;

  return new;
end;
$$;

revoke all on function public.materialize_design_screen_generate() from public, anon, authenticated, service_role;
grant execute on function public.materialize_design_screen_generate()
  to service_role;
