-- Keep images off the room-readable generation log. Queue and attach in one
-- transaction so a worker cannot claim an edit without its selection.
create table public.design_screen_edit_contexts (
  task_id uuid primary key references public.design_screen_generations(task_id) on delete cascade,
  selection jsonb not null
);
alter table public.design_screen_edit_contexts enable row level security;
revoke all on table public.design_screen_edit_contexts from public, anon, authenticated, service_role;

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
        'screenKey', coalesce(screen.screen_key, 'screen-' || screen.id::text),
        'sourceKind', version.source_kind,
        'files', version.files,
        'entry', version.entry,
        'markup', version.markup,
        'styles', version.styles,
        'actions', version.actions_json
      )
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

-- The existing materializer owns events and compare-and-swap promotion. Apply
-- compact patches before its insert, so an old connector (or a sibling in a
-- create batch) can never overwrite a Canvas source with generated markup.
create function public.apply_screen_file_edits() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  base public.design_screen_versions;
  result jsonb;
  patch jsonb;
  path text;
  original text;
  needle text;
  pos integer;
begin
  select * into strict base from public.design_screen_versions
  where id = new.base_version_id and screen_id = new.screen_id;
  if base.source_kind = 'legacy' then return new; end if;

  select t.result_json->'payload' into result
  from public.ai_tasks t join public.design_screen_generations g on g.task_id = t.id
  where t.id = new.originating_task_id and g.screen_id = new.screen_id
    and g.base_version_id = base.id;
  if result->>'baseVersionId' is distinct from base.id::text
    or jsonb_array_length(result->'screens') is distinct from 1
    or coalesce(jsonb_array_length(result->'edits'), 0) not between 1 and 32 then
    raise exception 'screen_file_edit_required';
  end if;
  new.source_kind := base.source_kind;
  new.entry := base.entry;
  new.links := base.links;
  new.files := base.files;
  new.markup := base.markup;
  new.styles := base.styles;
  new.actions_json := base.actions_json;
  for patch in select value from jsonb_array_elements(result->'edits') loop
    path := patch->>'path';
    original := new.files->>path;
    needle := patch->>'before';
    pos := strpos(original, needle);
    if coalesce(pos, 0) = 0 or needle = '' or needle = original
      or strpos(substr(original, pos + 1), needle) > 0
      or jsonb_typeof(patch->'after') is distinct from 'string' then
      raise exception 'invalid_screen_file_edit';
    end if;
    new.files := jsonb_set(new.files, array[path],
      to_jsonb(overlay(original placing (patch->>'after') from pos for length(needle))));
  end loop;
  if not public.canvas_screen_files_valid(new.files, new.entry) then
    raise exception 'invalid_screen_files';
  end if;
  return new;
end;
$$;
revoke all on function public.apply_screen_file_edits() from public, anon, authenticated, service_role;
create trigger apply_screen_file_edits before insert on public.design_screen_versions
for each row when (new.originating_task_id is not null and new.base_version_id is not null)
execute function public.apply_screen_file_edits();
