-- An explicit delete of a screen frame or flow card on the Canvas removes the
-- screen or flow, so the Mac does not place it back on the next open; undo
-- restores it.
begin;
create extension if not exists pgtap with schema extensions;
select plan(31);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('e1000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'board-owner@example.com', '', now(), '{}', '{}', now(), now()),
  ('e1000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', 'board-viewer@example.com', '', now(), '{}', '{}', now(), now());
insert into public.workspaces (id, name, created_by)
values ('e2000000-0000-4000-8000-000000000001', 'Board Workspace', 'e1000000-0000-4000-8000-000000000001');
insert into public.memberships (workspace_id, user_id, role)
values ('e2000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000002', 'member');
insert into public.projects (id, workspace_id, name, created_by)
values ('e3000000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000001', 'Board Project',
  'e1000000-0000-4000-8000-000000000001');
insert into public.rooms (id, workspace_id, project_id, name, owner_id)
values
  ('e4000000-0000-4000-8000-000000000001', 'e2000000-0000-4000-8000-000000000001',
   'e3000000-0000-4000-8000-000000000001', 'Main', 'e1000000-0000-4000-8000-000000000001'),
  ('e4000000-0000-4000-8000-000000000002', 'e2000000-0000-4000-8000-000000000001',
   'e3000000-0000-4000-8000-000000000001', 'Other', 'e1000000-0000-4000-8000-000000000001');
insert into public.room_participants (room_id, user_id, access, added_by)
values ('e4000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000002', 'view',
  'e1000000-0000-4000-8000-000000000001');

-- A Star task, so the chat can have a site flow.
insert into public.execution_devices (id, user_id, name, platform, token_hash, status)
values ('e7000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000001', 'Board Mac', 'macos',
  repeat('e', 64), 'active');
insert into public.provider_connections (user_id, device_id, provider, installation, authentication, compatibility)
values ('e1000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000001', 'codex', 'installed',
  'authenticated', 'supported');
insert into public.ai_user_preferences (user_id, default_device_id, default_provider)
values ('e1000000-0000-4000-8000-000000000001', 'e7000000-0000-4000-8000-000000000001', 'codex');
insert into public.ai_tasks (id, initiating_user_id, workspace_id, room_id, device_id,
  provider, kind, status, instruction, context_manifest_json)
values ('e8000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000001',
  'e2000000-0000-4000-8000-000000000001', 'e4000000-0000-4000-8000-000000000001',
  'e7000000-0000-4000-8000-000000000001', 'codex', 'room_reply', 'completed', 'Star',
  '{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}');

-- Loose screens, two design flows sharing "shared", a site flow whose plan
-- names a design screen's key, and a screen in another chat.
insert into public.design_screens (id, room_id, workspace_id, name, state, screen_key, created_by)
values
  ('e5000000-0000-4000-8000-000000000001', 'e4000000-0000-4000-8000-000000000001',
   'e2000000-0000-4000-8000-000000000001', 'Loose', 'built', null, 'e1000000-0000-4000-8000-000000000001'),
  ('e5000000-0000-4000-8000-000000000002', 'e4000000-0000-4000-8000-000000000001',
   'e2000000-0000-4000-8000-000000000001', 'Welcome', 'built', 'welcome', 'e1000000-0000-4000-8000-000000000001'),
  ('e5000000-0000-4000-8000-000000000003', 'e4000000-0000-4000-8000-000000000001',
   'e2000000-0000-4000-8000-000000000001', 'Shared', 'built', 'shared', 'e1000000-0000-4000-8000-000000000001'),
  ('e5000000-0000-4000-8000-000000000004', 'e4000000-0000-4000-8000-000000000002',
   'e2000000-0000-4000-8000-000000000001', 'Elsewhere', 'built', null, 'e1000000-0000-4000-8000-000000000001'),
  ('e5000000-0000-4000-8000-000000000005', 'e4000000-0000-4000-8000-000000000001',
   'e2000000-0000-4000-8000-000000000001', 'About', 'built', 'about', 'e1000000-0000-4000-8000-000000000001'),
  ('e5000000-0000-4000-8000-000000000006', 'e4000000-0000-4000-8000-000000000001',
   'e2000000-0000-4000-8000-000000000001', 'Pricing', 'built', 'pricing', 'e1000000-0000-4000-8000-000000000001');
insert into public.design_flows (id, room_id, name, kind, star_id, plan, status)
values
  ('e6000000-0000-4000-8000-000000000001', 'e4000000-0000-4000-8000-000000000001', 'Onboarding', 'design', null,
   '{"screens":[{"key":"welcome","role":"main"},{"key":"shared","role":"side"}],"links":[]}', 'ready'),
  ('e6000000-0000-4000-8000-000000000002', 'e4000000-0000-4000-8000-000000000001', 'Settings', 'design', null,
   '{"screens":[{"key":"shared","role":"main"}],"links":[]}', 'ready'),
  ('e6000000-0000-4000-8000-000000000003', 'e4000000-0000-4000-8000-000000000001', 'Site', 'site',
   'e8000000-0000-4000-8000-000000000001',
   '{"screens":[{"key":"pricing","role":"main"}],"links":[]}', 'ready');

create function pg_temp.gone(screen uuid) returns boolean language sql as
  $$ select deleted_at is not null from public.design_screens where id = screen $$;
create function pg_temp.flow_gone(flow uuid) returns boolean language sql as
  $$ select deleted_at is not null from public.design_flows where id = flow $$;
create function pg_temp.remove(screens uuid[], flows uuid[], deleted boolean) returns void language sql as
  $$ select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001', screens, flows, deleted) $$;

-- 1-2: who may call it
select throws_ok(
  $$ select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001',
       array['e5000000-0000-4000-8000-000000000001']::uuid[], '{}', true) $$,
  'P0001', 'not_authorized', 'an anonymous caller cannot remove screens');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'e1000000-0000-4000-8000-000000000002', true);
select throws_ok(
  $$ select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001',
       array['e5000000-0000-4000-8000-000000000001']::uuid[], '{}', true) $$,
  'P0001', 'not_authorized', 'a view-only participant cannot remove screens');
select set_config('request.jwt.claim.sub', 'e1000000-0000-4000-8000-000000000001', true);

-- 3-5: screens on their own
select pg_temp.remove(array['e5000000-0000-4000-8000-000000000001', 'e5000000-0000-4000-8000-000000000004',
  'e5000000-0000-4000-8000-000000000003']::uuid[], '{}', true);
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000001'), 'a deleted screen frame removes its screen');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000004'), 'a screen of another chat is untouched');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000003'), 'a screen a live flow uses is not removed on its own');

-- 6-9: a flow takes only its own screens
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000001']::uuid[], true);
select ok(pg_temp.flow_gone('e6000000-0000-4000-8000-000000000001'), 'a deleted flow card removes its flow');
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000002'), 'the flow takes its own screens');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000003'), 'a screen another flow still uses stays');
select ok(not pg_temp.flow_gone('e6000000-0000-4000-8000-000000000002'), 'the other flow stays');

-- 10-12: undo
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000001']::uuid[], false);
select ok(not pg_temp.flow_gone('e6000000-0000-4000-8000-000000000001'), 'undo restores the flow');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000002'), 'and the screens removed with it');
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000001'), 'but not screens removed separately');

-- 13: undoing one of two flows that shared a screen brings the screen back
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000001']::uuid[], true);
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000002']::uuid[], true);
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000001']::uuid[], false);
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000003'),
  'the shared screen comes back with the flow that was undone');
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000002']::uuid[], false);

-- 14: a screen removed in the same call as a flow is not brought back by the flow's undo
select pg_temp.remove(array['e5000000-0000-4000-8000-000000000005']::uuid[],
  array['e6000000-0000-4000-8000-000000000002']::uuid[], true);
reset role;
update public.design_flows set plan = '{"screens":[{"key":"shared","role":"main"},{"key":"about","role":"side"}],"links":[]}'
where id = 'e6000000-0000-4000-8000-000000000002';
set local role authenticated;
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000002']::uuid[], false);
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000005'), 'a screen deleted on its own stays deleted');

-- 15-17: a site flow takes no screens
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000003']::uuid[], true);
select ok(pg_temp.flow_gone('e6000000-0000-4000-8000-000000000003'), 'a site flow card removes the site flow');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000006'), 'but no design screen with it');
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000003']::uuid[], false);
select ok(not pg_temp.flow_gone('e6000000-0000-4000-8000-000000000003'), 'undo restores the site flow');

-- 18-19: undo of a single screen
select pg_temp.remove(array['e5000000-0000-4000-8000-000000000001']::uuid[], '{}', false);
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000001'), 'undo restores a removed screen');
select pg_temp.remove(array['e5000000-0000-4000-8000-000000000005']::uuid[], '{}', false);
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000005'), 'and one deleted alongside a flow');

-- 20-21: a screen whose key a newer live screen took stays deleted on undo
select pg_temp.remove(array['e5000000-0000-4000-8000-000000000006']::uuid[], '{}', true);
reset role;
insert into public.design_screens (id, room_id, workspace_id, name, state, screen_key, created_by)
values ('e5000000-0000-4000-8000-000000000007', 'e4000000-0000-4000-8000-000000000001',
  'e2000000-0000-4000-8000-000000000001', 'Pricing again', 'built', 'pricing',
  'e1000000-0000-4000-8000-000000000001');
set local role authenticated;
select lives_ok(
  $$ select pg_temp.remove(array['e5000000-0000-4000-8000-000000000006']::uuid[], '{}', false) $$,
  'restoring a screen whose key was taken does not fail');
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000006'), 'and leaves it deleted');

-- 23-26: a flow reusing a key of an earlier deleted flow, both deleted, then undone
reset role;
insert into public.design_screens (id, room_id, workspace_id, name, state, screen_key, flow_node_id, created_by)
values ('e5000000-0000-4000-8000-000000000011', 'e4000000-0000-4000-8000-000000000001',
  'e2000000-0000-4000-8000-000000000001', 'Start', 'built', 'start', 'node-start', 'e1000000-0000-4000-8000-000000000001');
insert into public.design_flows (id, room_id, name, kind, plan, status)
values ('e6000000-0000-4000-8000-000000000011', 'e4000000-0000-4000-8000-000000000001', 'First', 'design',
  '{"screens":[{"key":"start","role":"main"}],"links":[]}', 'ready');
set local role authenticated;
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000011']::uuid[], true);
reset role;
insert into public.design_screens (id, room_id, workspace_id, name, state, screen_key, flow_node_id, created_by)
values ('e5000000-0000-4000-8000-000000000012', 'e4000000-0000-4000-8000-000000000001',
  'e2000000-0000-4000-8000-000000000001', 'Start again', 'built', 'start', 'node-start', 'e1000000-0000-4000-8000-000000000001');
insert into public.design_flows (id, room_id, name, kind, plan, status)
values ('e6000000-0000-4000-8000-000000000012', 'e4000000-0000-4000-8000-000000000001', 'Second', 'design',
  '{"screens":[{"key":"start","role":"main"}],"links":[]}', 'ready');
set local role authenticated;
select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000012']::uuid[], true);
select lives_ok(
  $$ select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000012']::uuid[], false) $$,
  'undoing a flow whose key an older deleted flow also used does not fail');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000012') and pg_temp.gone('e5000000-0000-4000-8000-000000000011'),
  'it brings back its own screen, not the older one');
select lives_ok(
  $$ select pg_temp.remove('{}', array['e6000000-0000-4000-8000-000000000011']::uuid[], false) $$,
  'undoing the older flow while a live screen has the key does not fail');
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000011') and not pg_temp.flow_gone('e6000000-0000-4000-8000-000000000011'),
  'the older flow comes back, its screen stays deleted');

-- 27-28: two deleted screens for one key restored together: only the newest comes back
select pg_temp.remove(array['e5000000-0000-4000-8000-000000000012']::uuid[], '{}', true);
reset role;
update public.design_flows set deleted_at = now() where id in
  ('e6000000-0000-4000-8000-000000000011', 'e6000000-0000-4000-8000-000000000012');
update public.design_screens set deleted_at = now() - interval '1 hour'
where id = 'e5000000-0000-4000-8000-000000000011';
set local role authenticated;
select lives_ok(
  $$ select pg_temp.remove(array['e5000000-0000-4000-8000-000000000011', 'e5000000-0000-4000-8000-000000000012']::uuid[],
       '{}', false) $$,
  'restoring two screens with one key does not fail');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000012') and pg_temp.gone('e5000000-0000-4000-8000-000000000011'),
  'the newest one comes back');

-- 29-31: nothing the saved board still shows is deleted
reset role;
insert into public.room_excalidraw_boards (room_id, revision, document, updated_by)
values ('e4000000-0000-4000-8000-000000000001', 1, jsonb_build_object('version', 1, 'screens', '[]'::jsonb,
  'elements', jsonb_build_array(
    jsonb_build_object('id', 'f1', 'type', 'embeddable', 'link', 'orion-screen://ds-e5000000-0000-4000-8000-000000000001'),
    jsonb_build_object('id', 'f2', 'type', 'embeddable', 'link', 'orion-flow://e6000000-0000-4000-8000-000000000001'),
    jsonb_build_object('id', 'f3', 'type', 'embeddable', 'isDeleted', true,
      'link', 'orion-screen://ds-e5000000-0000-4000-8000-000000000007'))),
  'e1000000-0000-4000-8000-000000000001');
set local role authenticated;
select pg_temp.remove(array['e5000000-0000-4000-8000-000000000001']::uuid[],
  array['e6000000-0000-4000-8000-000000000001']::uuid[], true);
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000001'), 'a screen whose frame is on the saved board stays');
select ok(not pg_temp.flow_gone('e6000000-0000-4000-8000-000000000001'), 'a flow whose card is on the saved board stays');
select pg_temp.remove(array['e5000000-0000-4000-8000-000000000007']::uuid[], '{}', true);
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000007'), 'a deleted frame on the saved board does not count');

-- 22
select throws_ok(
  $$ select pg_temp.remove(array_fill('e5000000-0000-4000-8000-000000000001'::uuid, array[201]), '{}', true) $$,
  '22023', 'invalid_canvas_items', 'a request is limited to 200 screens');
reset role;

select * from finish();
rollback;
