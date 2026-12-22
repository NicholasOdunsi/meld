-- Saved screen versions, layout versions and handoff snapshots are immutable:
-- their triggers refuse every delete and most updates. That also refused the
-- cascade when their chat is deleted, so a chat with even one saved screen
-- version (any Canvas with built screens) could not be deleted, and neither
-- could its project ("We could not delete the project.").
--
-- Same rule protect_accepted_prd already uses: once the chat row is gone the
-- rows are being removed with it, and the cascade (including the SET NULL on
-- originating_task_id when the chat's tasks go) is let through. While the chat
-- exists nothing changes.

create or replace function public.protect_design_screen_version()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.rooms as room where room.id = old.room_id) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'DELETE' then
    raise exception 'design_screen_version_immutable' using errcode = 'P0001';
  end if;
  if new.markup is distinct from old.markup
    or new.styles is distinct from old.styles
    or new.script is distinct from old.script
    or new.actions_json is distinct from old.actions_json
    or new.screen_id is distinct from old.screen_id
    or new.room_id is distinct from old.room_id
    or new.base_version_id is distinct from old.base_version_id
    or new.profile_version_id is distinct from old.profile_version_id
    or new.originating_task_id is distinct from old.originating_task_id
    or new.created_by is distinct from old.created_by
    or new.created_at is distinct from old.created_at
    or old.promoted
    or not new.promoted
  then
    raise exception 'design_screen_version_immutable' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

create or replace function public.protect_design_layout_version()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.rooms as room where room.id = old.room_id) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  if tg_op = 'DELETE' then
    raise exception 'design_layout_version_immutable' using errcode = 'P0001';
  end if;
  if new.shell_markup is distinct from old.shell_markup
    or new.shell_styles is distinct from old.shell_styles
    or new.actions_json is distinct from old.actions_json
    or new.layout_id is distinct from old.layout_id
    or new.room_id is distinct from old.room_id
    or new.workspace_id is distinct from old.workspace_id
    or new.base_version_id is distinct from old.base_version_id
    or new.profile_version_id is distinct from old.profile_version_id
    or new.originating_task_id is distinct from old.originating_task_id
    or new.created_by is distinct from old.created_by
    or new.created_at is distinct from old.created_at
    or old.promoted
    or not new.promoted
  then
    raise exception 'design_layout_version_immutable' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

create or replace function public.protect_design_handoff()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.rooms as room where room.id = old.room_id) then
    return case when tg_op = 'DELETE' then old else new end;
  end if;
  raise exception 'design_handoff_immutable' using errcode = 'P0001';
  return null;
end;
$$;
