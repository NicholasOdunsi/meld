-- Removing a screen frame or flow card on the Canvas removes the screen or
-- flow, so the Mac does not place it back on the next open; undo restores it.
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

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

-- A loose screen, a flow with two screens (one shared with a second flow), and a
-- screen in another chat.
insert into public.design_screens (id, room_id, workspace_id, name, state, screen_key, created_by)
values
  ('e5000000-0000-4000-8000-000000000001', 'e4000000-0000-4000-8000-000000000001',
   'e2000000-0000-4000-8000-000000000001', 'Loose', 'built', null, 'e1000000-0000-4000-8000-000000000001'),
  ('e5000000-0000-4000-8000-000000000002', 'e4000000-0000-4000-8000-000000000001',
   'e2000000-0000-4000-8000-000000000001', 'Welcome', 'built', 'welcome', 'e1000000-0000-4000-8000-000000000001'),
  ('e5000000-0000-4000-8000-000000000003', 'e4000000-0000-4000-8000-000000000001',
   'e2000000-0000-4000-8000-000000000001', 'Shared', 'built', 'shared', 'e1000000-0000-4000-8000-000000000001'),
  ('e5000000-0000-4000-8000-000000000004', 'e4000000-0000-4000-8000-000000000002',
   'e2000000-0000-4000-8000-000000000001', 'Elsewhere', 'built', null, 'e1000000-0000-4000-8000-000000000001');
insert into public.design_flows (id, room_id, name, kind, plan, status)
values
  ('e6000000-0000-4000-8000-000000000001', 'e4000000-0000-4000-8000-000000000001', 'Onboarding', 'design',
   '{"screens":[{"key":"welcome","role":"main"},{"key":"shared","role":"side"}],"links":[]}', 'ready'),
  ('e6000000-0000-4000-8000-000000000002', 'e4000000-0000-4000-8000-000000000001', 'Settings', 'design',
   '{"screens":[{"key":"shared","role":"main"}],"links":[]}', 'ready');

create function pg_temp.gone(screen uuid) returns boolean language sql as
  $$ select deleted_at is not null from public.design_screens where id = screen $$;
create function pg_temp.flow_gone(flow uuid) returns boolean language sql as
  $$ select deleted_at is not null from public.design_flows where id = flow $$;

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
select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001',
  array['e5000000-0000-4000-8000-000000000001', 'e5000000-0000-4000-8000-000000000004']::uuid[], '{}', true);
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000001'), 'a removed screen frame removes its screen');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000004'), 'a screen of another chat is untouched');

select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001',
  '{}', array['e6000000-0000-4000-8000-000000000001']::uuid[], true);
select ok(pg_temp.flow_gone('e6000000-0000-4000-8000-000000000001'), 'a removed flow card removes its flow');
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000002'), 'the flow takes its own screens');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000003'), 'a screen another flow still uses stays');
select ok(not pg_temp.flow_gone('e6000000-0000-4000-8000-000000000002'), 'the other flow stays');

-- Undo.
select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001',
  '{}', array['e6000000-0000-4000-8000-000000000001']::uuid[], false);
select ok(not pg_temp.flow_gone('e6000000-0000-4000-8000-000000000001'), 'undo restores the flow');
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000002'), 'and the screens removed with it');
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000001'), 'but not screens removed separately');

select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001',
  array['e5000000-0000-4000-8000-000000000001']::uuid[], '{}', false);
select ok(not pg_temp.gone('e5000000-0000-4000-8000-000000000001'), 'undo restores a removed screen');

-- A screen whose key a newer live screen took stays deleted on undo.
select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001',
  array['e5000000-0000-4000-8000-000000000002']::uuid[], '{}', true);
reset role;
insert into public.design_screens (id, room_id, workspace_id, name, state, screen_key, created_by)
values ('e5000000-0000-4000-8000-000000000005', 'e4000000-0000-4000-8000-000000000001',
  'e2000000-0000-4000-8000-000000000001', 'Welcome again', 'built', 'welcome',
  'e1000000-0000-4000-8000-000000000001');
set local role authenticated;
select lives_ok(
  $$ select public.set_canvas_items_deleted('e4000000-0000-4000-8000-000000000001',
       array['e5000000-0000-4000-8000-000000000002']::uuid[], '{}', false) $$,
  'restoring a screen whose key was taken does not fail');
select ok(pg_temp.gone('e5000000-0000-4000-8000-000000000002'), 'and leaves it deleted');
reset role;

select * from finish();
rollback;
