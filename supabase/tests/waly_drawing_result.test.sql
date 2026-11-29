begin;

create extension if not exists pgtap with schema extensions;
select plan(7);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('10000000-0000-4000-8000-000000000001','authenticated','authenticated','route-owner@example.com','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now()),
  ('10000000-0000-4000-8000-000000000002','authenticated','authenticated','route-viewer@example.com','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now());

insert into public.workspaces (id, name, created_by)
values ('20000000-0000-4000-8000-000000000001','Star routing','10000000-0000-4000-8000-000000000001');
insert into public.projects (id, workspace_id, name, created_by)
values ('70000000-0000-4000-8000-000000000007','20000000-0000-4000-8000-000000000001','Routing project','10000000-0000-4000-8000-000000000001');
insert into public.memberships (workspace_id, user_id, role)
values ('20000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','member');
insert into public.rooms (id, workspace_id, project_id, name, owner_id)
values ('40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','70000000-0000-4000-8000-000000000007','Routing room','10000000-0000-4000-8000-000000000001');
insert into public.room_participants (room_id, user_id, access, added_by)
values ('40000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002','view','10000000-0000-4000-8000-000000000001');
insert into public.execution_devices (id, user_id, name, platform, token_hash, status)
values ('30000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','Routing Mac','macos',repeat('1',64),'active');
insert into public.provider_connections (user_id, device_id, provider, installation, authentication, compatibility)
values ('10000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','codex','installed','authenticated','supported');

insert into public.ai_tasks (id, initiating_user_id, workspace_id, room_id, device_id,
  provider, kind, status, instruction, context_manifest_json, result_json)
values
  ('60000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','codex','waly_drawing','completed','Classify this','{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}', '{"kind":"waly_drawing","payload":{"title":"Sign up","nodes":[{"id":"form","label":"Fill in form","shape":"box","column":0,"row":0}],"edges":[]},"partial":false}'),
  ('60000000-0000-4000-8000-000000000003','10000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','codex','waly_drawing','queued','Still running','{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}', null);

set local role authenticated;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);

select lives_ok($$select public.create_ai_task(
  '40000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001',
  'codex', 'waly_drawing', '{"request":"Revise this draft","current":{"title":"Sign up","nodes":[{"id":"form","label":"Fill in form","shape":"box","column":0,"row":0}],"edges":[]}}',
  '{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}'::jsonb
)$$, 'an owner can queue a private drawing task');
select is(public.read_waly_drawing_result('60000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001'),
  '{"status":"ready","drawing":{"title":"Sign up","nodes":[{"id":"form","label":"Fill in form","shape":"box","column":0,"row":0}],"edges":[]}}'::jsonb, 'the owner can read the drawing');
select is(public.read_waly_drawing_result('60000000-0000-4000-8000-000000000003','40000000-0000-4000-8000-000000000001'),
  '{"status":"pending"}'::jsonb, 'the owner can check a pending task');
select is(public.read_waly_drawing_result('60000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000002'),
  null::jsonb, 'the owner must supply the correct room');
select is((select count(*) from public.ai_tasks where kind = 'waly_drawing'),
  3::bigint, 'the owner can see their tasks');

select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
select is(public.read_waly_drawing_result('60000000-0000-4000-8000-000000000001','40000000-0000-4000-8000-000000000001'),
  null::jsonb, 'another room participant cannot read the result');
select is((select count(*) from public.ai_tasks where kind = 'waly_drawing'),
  0::bigint, 'another room participant cannot read the input or output via the task table');

select * from finish();
rollback;
