-- Request types for screen generation, variations that never overwrite the
-- source screen, chat edits of an existing screen, and the room screen list.

alter table public.design_screen_generations
  add column if not exists request_type text,
  add column if not exists variation_count integer;

alter table public.design_screen_generations
  drop constraint if exists design_screen_generations_request_type_check;
alter table public.design_screen_generations
  add constraint design_screen_generations_request_type_check
  check (
    request_type is null
    or request_type in ('edit_scoped', 'edit_full', 'variations', 'create_screen', 'create_flow', 'document', 'answer')
  );

alter table public.design_screen_generations
  drop constraint if exists design_screen_generations_variation_count_check;
alter table public.design_screen_generations
  add constraint design_screen_generations_variation_count_check
  check (variation_count is null or variation_count between 2 and 12);

create function public.set_design_generation_request(
  target_task_id uuid,
  target_request_type text,
  target_variation_count integer default null
) returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = 'P0001';
  end if;
  if target_request_type is not null
    and target_request_type not in ('edit_scoped', 'edit_full', 'variations', 'create_screen', 'create_flow', 'document', 'answer')
  then
    raise exception 'Invalid request type' using errcode = 'P0001';
  end if;
  update public.design_screen_generations as generation
  set request_type = target_request_type,
      variation_count = case
        when target_request_type = 'variations' then coalesce(target_variation_count, 3)
        else null
      end
  where generation.task_id = target_task_id
    and public.can_edit_room(generation.room_id);
end;
$$;
-- Internal only. Callers record the type in the same transaction that queues
-- the task, so a worker can never claim it untyped.
revoke all on function public.set_design_generation_request(uuid, text, integer)
  from public, anon, authenticated, service_role;

-- Queue a typed generation atomically. Only edit_scoped keeps the circle
-- context (20261219091938's patch path); other types rewrite or add screens.
create function public.create_design_screen_request_task(
  target_screen_id uuid,
  target_provider public.ai_provider,
  target_instruction text,
  target_model text,
  target_edit_context jsonb,
  target_request_type text,
  target_variation_count integer
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  queued jsonb;
begin
  if target_request_type is null
    or target_request_type not in ('edit_scoped', 'edit_full', 'variations', 'create_screen', 'create_flow')
  then
    raise exception 'Invalid request type' using errcode = 'P0001';
  end if;
  if target_request_type = 'edit_scoped' and target_edit_context is not null then
    queued := public.create_design_screen_edit_task(
      target_screen_id, target_provider, target_instruction, target_model, target_edit_context
    );
  else
    queued := public.create_design_screen_generate_task(
      target_screen_id, target_provider, target_instruction, target_model
    );
  end if;
  perform public.set_design_generation_request(
    (queued ->> 'id')::uuid, target_request_type, target_variation_count
  );
  return queued;
end;
$$;
revoke all on function public.create_design_screen_request_task(uuid, public.ai_provider, text, text, jsonb, text, integer)
  from public, anon, authenticated, service_role;
grant execute on function public.create_design_screen_request_task(uuid, public.ai_provider, text, text, jsonb, text, integer)
  to authenticated;


create or replace function public.get_design_screen_generation(target_task_id uuid)
returns table (
  task_id uuid,
  screen_id uuid,
  version_id uuid,
  promoted boolean
)
language sql
stable
security definer
set search_path = ''
as $$
  select generation.task_id,
    coalesce(variation.screen_id, generation.screen_id),
    coalesce(variation.id, version.id),
    coalesce(variation.promoted, version.promoted)
  from public.design_screen_generations as generation
  left join public.design_screen_versions as version
    on version.originating_task_id = generation.task_id
    and version.screen_id = generation.screen_id
  left join lateral (
    select v.id, v.screen_id, v.promoted
    from public.design_screen_versions as v
    where v.originating_task_id = generation.task_id
      and v.screen_id <> generation.screen_id
      and coalesce(generation.request_type, '') = 'variations'
    order by v.created_at, v.id
    limit 1
  ) as variation on true
  where generation.task_id = target_task_id
    and public.is_room_participant(generation.room_id);
$$;

-- Write a Canvas version from a generate task. The trigger has no auth.uid(),
-- so this mirrors insert_and_promote_screen_version with source files.
create function public.insert_and_promote_canvas_screen_version(
  target_screen_id uuid,
  new_kind text,
  new_files jsonb,
  new_entry text,
  base_version uuid,
  profile_version uuid,
  task_id uuid,
  author uuid
) returns public.design_screen_versions
language plpgsql
security definer
set search_path = ''
as $$
declare
  screen public.design_screens;
  inserted public.design_screen_versions;
  promoted_count integer;
begin
  select * into screen
  from public.design_screens
  where id = target_screen_id
  for update;

  if screen.id is null then
    raise exception 'design_screen_not_found' using errcode = 'P0001';
  end if;
  if new_kind is null or new_kind not in ('html', 'react')
    or not public.canvas_screen_files_valid(new_files, new_entry)
  then
    raise exception 'invalid_canvas_screen' using errcode = 'P0001';
  end if;

  -- A rewrite keeps the base's outgoing links; a new screen starts empty.
  insert into public.design_screen_versions (
    screen_id, room_id, markup, styles, script, actions_json,
    source_kind, files, entry, links, base_version_id, profile_version_id,
    originating_task_id, created_by
  ) values (
    target_screen_id, screen.room_id, '', '', null, '[]'::jsonb,
    new_kind, new_files, new_entry,
    coalesce((select v.links from public.design_screen_versions v where v.id = base_version), '{}'),
    base_version, profile_version, task_id, author
  )
  returning * into inserted;

  update public.design_screens
  set current_version_id = inserted.id,
      state = 'built',
      updating = false,
      updated_at = now()
  where id = target_screen_id
    and current_version_id is not distinct from base_version;

  get diagnostics promoted_count = row_count;

  if promoted_count > 0 then
    update public.design_screen_versions
    set promoted = true
    where id = inserted.id;
    inserted.promoted := true;
  else
    update public.design_screens
    set updating = false,
        updated_at = now()
    where id = target_screen_id;
  end if;

  return inserted;
end;
$$;

revoke all on function public.insert_and_promote_canvas_screen_version(
  uuid, text, jsonb, text, uuid, uuid, uuid, uuid
) from public, anon, authenticated, service_role;
grant execute on function public.insert_and_promote_canvas_screen_version(
  uuid, text, jsonb, text, uuid, uuid, uuid, uuid
) to service_role;

-- Rebuilt from 20261219091938 (keeps its Canvas-sibling skip and patch path;
-- release-on-failure stays in release_design_screen_generation). Adds request
-- types: variations insert new screens beside the source, documents and
-- answers build nothing, and a Canvas screen keeps its files on a rewrite.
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
  keep_source boolean := false;
  is_variations boolean := false;
  source_x double precision;
  source_y double precision;
  source_version public.design_screen_versions;
  target_version public.design_screen_versions;
  canvas_kind text;
  canvas_entry text;
  canvas_files jsonb;
  write_canvas boolean := false;
  patch_edit boolean := false;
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

  -- Documents and answers are not screens. Never build one from them.
  if generation.task_id is null
    or coalesce(generation.request_type, '') in ('document', 'answer')
  then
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

  -- Variations never rewrite a built source screen; every returned screen is
  -- inserted beside it. With no source version (nothing was selected, so the
  -- request made a fresh screen) the first variation fills that screen, so no
  -- empty placeholder is left behind.
  is_variations := coalesce(generation.request_type, '') = 'variations';
  keep_source := is_variations and generation.base_version_id is not null;
  if keep_source then
    select screen.canvas_x, screen.canvas_y
      into source_x, source_y
    from public.design_screens as screen
    where screen.id = generation.screen_id;
  end if;

  select * into source_version
  from public.design_screen_versions
  where id = generation.base_version_id;

  for elem in select * from jsonb_array_elements(screens)
  loop
    if jsonb_typeof(elem) <> 'object'
      or jsonb_typeof(elem -> 'actions') <> 'array'
      or (
        jsonb_typeof(elem -> 'markup') <> 'string'
        and jsonb_typeof(elem -> 'files') <> 'object'
      )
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

    if is_variations and (keep_source or idx > 0) then
      -- Variations always become NEW screens. They never land on the source
      -- or on any other existing screen, even if a result reused its key. A
      -- key another live screen already holds is dropped, not claimed.
      if screen_key_val is not null and exists (
        select 1 from public.design_screens as screen
        where screen.room_id = generation.room_id
          and screen.screen_key = screen_key_val
          and screen.deleted_at is null
      ) then
        screen_key_val := null;
      end if;
    elsif idx = 0 then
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
    -- Keep an existing Canvas sibling as the navigation target.
    if idx > 0 and target_screen.id is not null and exists (
      select 1 from public.design_screen_versions v
      where v.id = target_screen.current_version_id and v.source_kind <> 'legacy'
    ) then
      idx := idx + 1;
      continue;
    end if;

    if target_screen.id is null then
      if keep_source then
        next_canvas_x := coalesce(source_x, 0) + 460 * (idx + 1);
      else
        select coalesce(max(screen.canvas_x), 0) + 460 into next_canvas_x
        from public.design_screens as screen
        where screen.room_id = generation.room_id
          and screen.deleted_at is null;
      end if;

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
        case when keep_source then coalesce(source_y, 0) else 0 end,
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
      when idx = 0 and not keep_source then generation.base_version_id
      else target_screen.current_version_id
    end;

    -- The version this element replaces: the pinned base for the task's own
    -- screen, otherwise the target's current version (none for new screens).
    target_version := null;
    select * into target_version
    from public.design_screen_versions
    where id = base_version;

    canvas_files := elem -> 'files';
    canvas_kind := coalesce(
      nullif(elem ->> 'sourceKind', ''),
      nullif(target_version.source_kind, 'legacy'),
      case when keep_source then nullif(source_version.source_kind, 'legacy') end
    );
    canvas_entry := coalesce(
      nullif(elem ->> 'entry', ''),
      target_version.entry,
      case when keep_source then source_version.entry end
    );
    write_canvas := jsonb_typeof(canvas_files) = 'object'
      and canvas_kind in ('html', 'react')
      and public.canvas_screen_files_valid(canvas_files, canvas_entry);
    -- 20261219091938's scoped edits arrive as markup-shaped rows; the
    -- apply_screen_file_edits trigger swaps in the patched Canvas files.
    patch_edit := idx = 0 and not keep_source
      and public.design_generation_uses_patch(generation);

    -- A Canvas screen keeps its files. A markup-only full rewrite must not
    -- convert it back to legacy storage.
    if (
      (coalesce(target_version.source_kind, 'legacy') <> 'legacy' and not write_canvas and not patch_edit)
      or (not write_canvas and jsonb_typeof(elem -> 'markup') <> 'string')
    ) then
      update public.design_screens
      set updating = false,
          updated_at = now()
      where id = target_screen.id;
      idx := idx + 1;
      continue;
    end if;

    if write_canvas then
      version := public.insert_and_promote_canvas_screen_version(
        target_screen.id,
        canvas_kind,
        canvas_files,
        canvas_entry,
        base_version,
        generation.profile_version_id,
        new.id,
        new.initiating_user_id
      );
    else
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
    end if;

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

  if keep_source then
    update public.design_screens
    set updating = false,
        updated_at = now()
    where id = generation.screen_id;
  end if;

  return new;
end;
$$;

revoke all on function public.materialize_design_screen_generate() from public, anon, authenticated, service_role;
grant execute on function public.materialize_design_screen_generate()
  to service_role;

create or replace function public.room_proposed_action_shape_ok(target_action jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(
    target_action in (
      '{"kind":"prd_generate"}'::jsonb,
      '{"kind":"prd_revise"}'::jsonb,
      '{"kind":"user_flow_generate"}'::jsonb
    )
    or (
      target_action = jsonb_build_object(
        'kind', 'decision_capture',
        'summary', target_action -> 'summary',
        'sourceMessageId', target_action -> 'sourceMessageId'
      )
      and jsonb_typeof(target_action -> 'summary') = 'string'
      and char_length(
        regexp_replace(
          target_action ->> 'summary',
          '^[[:space:]]+|[[:space:]]+$',
          '',
          'g'
        )
      ) between 1 and 5000
      and (
        jsonb_typeof(target_action -> 'sourceMessageId') = 'null'
        or (
          jsonb_typeof(target_action -> 'sourceMessageId') = 'string'
          and (target_action ->> 'sourceMessageId') ~*
            '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
        )
      )
    )
    or (
      jsonb_typeof(target_action) = 'object'
      and (target_action - 'requestType' - 'variationCount') = jsonb_build_object(
        'kind', 'design_screen',
        'instruction', target_action -> 'instruction',
        'name', target_action -> 'name',
        'screenId', target_action -> 'screenId'
      )
      and jsonb_typeof(target_action -> 'instruction') = 'string'
      and char_length(
        regexp_replace(
          target_action ->> 'instruction',
          '^[[:space:]]+|[[:space:]]+$',
          '',
          'g'
        )
      ) between 1 and 4000
      and (
        jsonb_typeof(target_action -> 'name') = 'null'
        or (
          jsonb_typeof(target_action -> 'name') = 'string'
          and char_length(
            regexp_replace(
              target_action ->> 'name',
              '^[[:space:]]+|[[:space:]]+$',
              '',
              'g'
            )
          ) between 1 and 80
        )
      )
      and (
        jsonb_typeof(target_action -> 'screenId') = 'null'
        or (
          jsonb_typeof(target_action -> 'screenId') = 'string'
          and (target_action ->> 'screenId') ~*
            '^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
        )
      )
      and (
        target_action -> 'requestType' is null
        or target_action ->> 'requestType' in ('edit_scoped', 'edit_full', 'variations', 'create_screen', 'create_flow')
      )
      and (
        target_action -> 'variationCount' is null
        or jsonb_typeof(target_action -> 'variationCount') = 'null'
        or (
          jsonb_typeof(target_action -> 'variationCount') = 'number'
          and (target_action ->> 'variationCount')::integer between 2 and 12
        )
      )
    ),
    false
  );
$$;

create or replace function public.start_design_proposal(
  target_message_id uuid,
  target_instruction text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  proposal public.messages;
  existing public.design_proposal_handoffs;
  created public.design_screens;
  chosen public.design_screens;
  task jsonb;
  wanted_id uuid;
  wanted_type text;
  wanted_count integer;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = 'P0001';
  end if;
  select * into proposal from public.messages
  where id = target_message_id for update;
  if proposal.id is null
    or proposal.proposed_action ->> 'kind' <> 'design_screen'
    or not public.can_edit_room(proposal.room_id)
  then
    raise exception 'Invalid design proposal' using errcode = 'P0001';
  end if;

  select * into existing from public.design_proposal_handoffs
  where message_id = target_message_id;
  if existing.message_id is not null then
    return jsonb_build_object('taskId', existing.task_id, 'screenId', existing.screen_id);
  end if;

  if target_instruction is null or length(btrim(target_instruction)) = 0
    or length(target_instruction) > 20000 then
    raise exception 'Invalid design instruction' using errcode = 'P0001';
  end if;

  wanted_type := proposal.proposed_action ->> 'requestType';
  wanted_count := nullif(proposal.proposed_action ->> 'variationCount', '')::integer;
  if proposal.proposed_action ->> 'screenId' is not null then
    wanted_id := (proposal.proposed_action ->> 'screenId')::uuid;
    select * into chosen
    from public.design_screens
    where id = wanted_id
      and room_id = proposal.room_id
      and deleted_at is null;
  end if;

  if chosen.id is not null then
    created := chosen;
  else
    created := public.create_design_screen(
      proposal.room_id,
      coalesce(nullif(proposal.proposed_action ->> 'name', ''), 'Screen')
    );
  end if;
  task := public.create_design_screen_generate_task(created.id, null, target_instruction);
  perform public.set_design_generation_request(
    (task ->> 'id')::uuid,
    coalesce(wanted_type, case when chosen.id is not null then 'edit_scoped' else 'create_screen' end),
    wanted_count
  );
  insert into public.design_proposal_handoffs(message_id, screen_id, task_id)
  values(target_message_id, created.id, (task ->> 'id')::uuid);
  perform public.set_design_generation_user_prompt(
    (task ->> 'id')::uuid, proposal.proposed_action ->> 'instruction'
  );
  return jsonb_build_object('taskId', task ->> 'id', 'screenId', created.id);
end;
$$;

-- 20261219091938's design layer, plus the task's request type. Added before
-- the 512 KiB check so the limit still covers the whole context.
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
  request_context jsonb;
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

  select jsonb_build_object(
    'requestType', generation.request_type,
    'variationCount', generation.variation_count
  )
  into request_context
  from public.design_screen_generations as generation
  where generation.task_id = target_task_id
    and generation.request_type is not null;
  if request_context is not null then
    hydrated_context := hydrated_context || jsonb_build_object('designRequest', request_context);
  end if;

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

-- The room screen list lets a chat reply target an existing screen.
alter function public.hydrate_authorized_room_context(uuid, uuid)
  rename to hydrate_authorized_room_context_pre_waly_request;

revoke all on function public.hydrate_authorized_room_context_pre_waly_request(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.hydrate_authorized_room_context_pre_waly_request(uuid, uuid)
  to service_role;

create function public.hydrate_authorized_room_context(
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
  screens jsonb;
begin
  hydrated_result := public.hydrate_authorized_room_context_pre_waly_request(
    target_task_id, target_attempt_id
  );
  if hydrated_result ->> 'status' <> 'ready'
    or hydrated_result #>> '{context,kind}' <> 'room_reply'
  then
    return hydrated_result;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', screen.id,
    'name', screen.name,
    'screenKey', screen.screen_key
  ) order by screen.created_at, screen.id), '[]'::jsonb)
  into screens
  from (
    select s.id, s.name, s.screen_key, s.created_at
    from public.design_screens as s
    where s.room_id = (hydrated_result #>> '{context,roomId}')::uuid
      and s.deleted_at is null
    -- The newest 80, matching AIContextPackage.roomScreens' max.
    order by s.created_at desc, s.id desc
    limit 80
  ) as screen;

  return jsonb_set(hydrated_result, '{context,roomScreens}', screens);
end;
$$;

revoke all on function public.hydrate_authorized_room_context(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.hydrate_authorized_room_context(uuid, uuid)
  to service_role;
