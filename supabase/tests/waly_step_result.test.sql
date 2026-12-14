begin;

create extension if not exists pgtap with schema extensions;
select plan(4);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('a1000000-0000-4000-8000-000000000001','authenticated','authenticated','step-owner@example.com','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now()),
  ('a1000000-0000-4000-8000-000000000002','authenticated','authenticated','step-viewer@example.com','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now());

insert into public.workspaces (id, name, created_by)
values ('a2000000-0000-4000-8000-000000000001','Waly step','a1000000-0000-4000-8000-000000000001');
insert into public.projects (id, workspace_id, name, created_by)
values ('a7000000-0000-4000-8000-000000000007','a2000000-0000-4000-8000-000000000001','Step project','a1000000-0000-4000-8000-000000000001');
insert into public.memberships (workspace_id, user_id, role)
values ('a2000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002','member');
insert into public.rooms (id, workspace_id, project_id, name, owner_id)
values ('a4000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','a7000000-0000-4000-8000-000000000007','Step room','a1000000-0000-4000-8000-000000000001');
insert into public.room_participants (room_id, user_id, access, added_by)
values ('a4000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000002','view','a1000000-0000-4000-8000-000000000001');
insert into public.execution_devices (id, user_id, name, platform, token_hash, status)
values ('a3000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','Step Mac','macos',repeat('2',64),'active');
insert into public.provider_connections (user_id, device_id, provider, installation, authentication, compatibility)
values ('a1000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001','codex','installed','authenticated','supported');

insert into public.ai_tasks (id, initiating_user_id, workspace_id, room_id, device_id,
  provider, kind, status, instruction, context_manifest_json, result_json)
values
  ('a6000000-0000-4000-8000-000000000001','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','a4000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001','codex','waly_step','completed','Plan this','{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}', '{"kind":"waly_step","payload":{"say":null,"steps":[{"tool":"show_site"}],"done":true},"partial":false}'),
  ('a6000000-0000-4000-8000-000000000003','a1000000-0000-4000-8000-000000000001','a2000000-0000-4000-8000-000000000001','a4000000-0000-4000-8000-000000000001','a3000000-0000-4000-8000-000000000001','codex','waly_step','queued','Still planning','{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}', null);

set local role authenticated;
select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000001',true);

select lives_ok($$select public.create_ai_task(
  'a4000000-0000-4000-8000-000000000001',
  'a3000000-0000-4000-8000-000000000001',
  'codex', 'waly_step', '{"request":"Show the site","snapshot":"","history":[]}',
  '{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}'::jsonb
)$$, 'an owner can queue a waly step before posting a message');
select is(public.read_waly_step_result('a6000000-0000-4000-8000-000000000001'),
  '{"say":null,"steps":[{"tool":"show_site"}],"done":true}'::jsonb, 'the owner can read the plan');
select is(public.read_waly_step_result('a6000000-0000-4000-8000-000000000003'),
  null::jsonb, 'a pending step has no plan');

select set_config('request.jwt.claim.sub','a1000000-0000-4000-8000-000000000002',true);
select is(public.read_waly_step_result('a6000000-0000-4000-8000-000000000001'),
  null::jsonb, 'a second participant cannot read the plan');

select * from finish();
rollback;
