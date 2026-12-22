-- A project full of Canvas work can still be deleted. The app deletes each chat
-- of the project and then the project (deleteProjectAndChats), as the owner.
-- Before 20261221090000 a chat with a design proposal handoff could not be
-- deleted: design_proposal_handoffs held its message, screen and task with
-- ON DELETE RESTRICT.
begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values ('da000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
  'project-delete@example.com', '', now(), '{}', '{}', now(), now());
insert into public.workspaces (id, name, created_by)
values ('db000000-0000-4000-8000-000000000001', 'Delete Workspace',
  'da000000-0000-4000-8000-000000000001');
insert into public.projects (id, workspace_id, name, created_by)
values ('dc000000-0000-4000-8000-000000000001',
  'db000000-0000-4000-8000-000000000001', 'Delete Project',
  'da000000-0000-4000-8000-000000000001');
insert into public.rooms (id, workspace_id, project_id, name, owner_id)
values ('dd000000-0000-4000-8000-000000000001',
  'db000000-0000-4000-8000-000000000001',
  'dc000000-0000-4000-8000-000000000001', 'Main',
  'da000000-0000-4000-8000-000000000001');
insert into public.execution_devices (id, user_id, name, platform, token_hash, status)
values ('d0000000-0000-4000-8000-000000000001',
  'da000000-0000-4000-8000-000000000001', 'Delete Mac', 'macos', repeat('d', 64), 'active');
insert into public.provider_connections (user_id, device_id, provider, installation, authentication, compatibility)
values ('da000000-0000-4000-8000-000000000001',
  'd0000000-0000-4000-8000-000000000001', 'codex', 'installed', 'authenticated', 'supported');
insert into public.ai_user_preferences (user_id, default_device_id, default_provider)
values ('da000000-0000-4000-8000-000000000001',
  'd0000000-0000-4000-8000-000000000001', 'codex');
insert into public.ai_tasks (id, initiating_user_id, workspace_id, room_id, device_id,
  provider, kind, status, instruction, context_manifest_json)
values ('d1000000-0000-4000-8000-000000000001',
  'da000000-0000-4000-8000-000000000001',
  'db000000-0000-4000-8000-000000000001',
  'dd000000-0000-4000-8000-000000000001',
  'd0000000-0000-4000-8000-000000000001',
  'codex', 'room_reply', 'completed', 'Reply',
  '{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}');
insert into public.messages (id, room_id, client_id, author_type, initiated_by,
  ai_task_id, provider, body, proposed_action)
values ('de000000-0000-4000-8000-000000000001',
  'dd000000-0000-4000-8000-000000000001',
  'df000000-0000-4000-8000-000000000001', 'product_agent',
  'da000000-0000-4000-8000-000000000001',
  'd1000000-0000-4000-8000-000000000001', 'codex', 'I will design it.',
  '{"kind":"design_screen","instruction":"A balance screen","name":"Balance","screenId":null}');

-- The other links that hold a message with ON DELETE RESTRICT.
insert into public.decisions (room_id, source_message_id, summary, created_by)
values ('dd000000-0000-4000-8000-000000000001',
  'de000000-0000-4000-8000-000000000001', 'Ship the balance screen',
  'da000000-0000-4000-8000-000000000001');
insert into public.attachments (id, room_id, message_id, uploaded_by, storage_path,
  original_name, mime_type, byte_size, extraction_status)
values ('d2000000-0000-4000-8000-000000000001',
  'dd000000-0000-4000-8000-000000000001',
  'de000000-0000-4000-8000-000000000001',
  'da000000-0000-4000-8000-000000000001', 'dd000000-0000-4000-8000-000000000001/brief.pdf', 'brief.pdf',
  'application/pdf', 10, 'pending');
insert into public.evidence (room_id, message_id, attachment_id, title, created_by)
values ('dd000000-0000-4000-8000-000000000001',
  'de000000-0000-4000-8000-000000000001',
  'd2000000-0000-4000-8000-000000000001', 'Brief',
  'da000000-0000-4000-8000-000000000001');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'da000000-0000-4000-8000-000000000001', true);
-- Bloom's proposal: a design screen, its generation, its task and the handoff row.
create temporary table started as
select public.start_design_proposal('de000000-0000-4000-8000-000000000001', 'A balance screen') as result;
reset role;

-- A saved version and a Canvas board, as a Canvas full of screens has.
-- Promoted and made by the proposal's task, so the task's delete also sets it null.
insert into public.design_screen_versions (screen_id, room_id, markup, styles, actions_json,
  originating_task_id, promoted, created_by)
select h.screen_id, 'dd000000-0000-4000-8000-000000000001', '<main>Balance</main>', '', '[]',
  h.task_id, true, 'da000000-0000-4000-8000-000000000001'
from public.design_proposal_handoffs h
where h.message_id = 'de000000-0000-4000-8000-000000000001';
update public.design_screens s set current_version_id = v.id
from public.design_screen_versions v
where v.screen_id = s.id and s.room_id = 'dd000000-0000-4000-8000-000000000001';
-- A layout version and a handoff snapshot, both immutable while the chat exists.
insert into public.design_layouts (id, room_id, workspace_id, name, created_by)
values ('d3000000-0000-4000-8000-000000000001', 'dd000000-0000-4000-8000-000000000001',
  'db000000-0000-4000-8000-000000000001', 'Shell', 'da000000-0000-4000-8000-000000000001');
insert into public.design_layout_versions (layout_id, room_id, workspace_id, shell_markup, shell_styles,
  actions_json, created_by)
values ('d3000000-0000-4000-8000-000000000001', 'dd000000-0000-4000-8000-000000000001',
  'db000000-0000-4000-8000-000000000001', '<main></main>', '', '[]', 'da000000-0000-4000-8000-000000000001');
insert into public.design_handoff_snapshots (room_id, workspace_id, manifest_json, created_by)
values ('dd000000-0000-4000-8000-000000000001', 'db000000-0000-4000-8000-000000000001', '{}',
  'da000000-0000-4000-8000-000000000001');
-- A task still running when the project is deleted.
insert into public.ai_tasks (id, initiating_user_id, workspace_id, room_id, device_id,
  provider, kind, status, instruction, context_manifest_json)
values ('d1000000-0000-4000-8000-000000000002',
  'da000000-0000-4000-8000-000000000001',
  'db000000-0000-4000-8000-000000000001',
  'dd000000-0000-4000-8000-000000000001',
  'd0000000-0000-4000-8000-000000000001',
  'codex', 'room_reply', 'queued', 'Still working',
  '{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}');
update public.ai_tasks set status = 'running'
where id = 'd1000000-0000-4000-8000-000000000002';
insert into public.room_excalidraw_boards (room_id, revision, document, updated_by)
values ('dd000000-0000-4000-8000-000000000001', 3,
  '{"version":1,"elements":[],"screens":[]}', 'da000000-0000-4000-8000-000000000001');

select is((select count(*)::integer from public.design_proposal_handoffs
  where message_id = 'de000000-0000-4000-8000-000000000001'), 1,
  'the chat has a design proposal handoff');
select is((select count(*)::integer from public.design_screen_versions
  where room_id = 'dd000000-0000-4000-8000-000000000001'), 1,
  'the chat has a saved screen version');

select throws_ok(
  $$ delete from public.design_screen_versions where room_id = 'dd000000-0000-4000-8000-000000000001' $$,
  'P0001', 'design_screen_version_immutable',
  'a saved version still cannot be deleted while its chat exists'
);

select throws_ok(
  $$ delete from public.design_layout_versions where room_id = 'dd000000-0000-4000-8000-000000000001' $$,
  'P0001', 'design_layout_version_immutable',
  'a layout version still cannot be deleted while its chat exists'
);
select throws_ok(
  $$ delete from public.design_handoff_snapshots where room_id = 'dd000000-0000-4000-8000-000000000001' $$,
  'P0001', 'design_handoff_immutable',
  'a handoff snapshot still cannot be deleted while its chat exists'
);
select is((select status::text from public.ai_tasks where id = 'd1000000-0000-4000-8000-000000000002'),
  'running', 'a task is still running');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'da000000-0000-4000-8000-000000000001', true);
select lives_ok(
  $$ delete from public.rooms where id = 'dd000000-0000-4000-8000-000000000001' $$,
  'the owner can delete a chat whose Canvas has Bloom-made screens'
);
select lives_ok(
  $$ delete from public.projects where id = 'dc000000-0000-4000-8000-000000000001' $$,
  'the project can then be deleted'
);
reset role;

select is((select count(*)::integer from public.projects
  where id = 'dc000000-0000-4000-8000-000000000001'), 0, 'the project is gone');
select is((select count(*)::integer from public.design_screens
  where room_id = 'dd000000-0000-4000-8000-000000000001'), 0,
  'its screens went with it');

select * from finish();
rollback;
