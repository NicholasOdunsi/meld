begin;

create extension if not exists pgtap with schema extensions;
select plan(32);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('f1000000-0000-4000-8000-000000000001','authenticated','authenticated','flow-owner@example.com','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now()),
  ('f1000000-0000-4000-8000-000000000002','authenticated','authenticated','flow-viewer@example.com','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now()),
  ('f1000000-0000-4000-8000-000000000003','authenticated','authenticated','flow-outsider@example.com','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now());

insert into public.workspaces (id, name, created_by)
values ('f2000000-0000-4000-8000-000000000001','Flows','f1000000-0000-4000-8000-000000000001');
insert into public.projects (id, workspace_id, name, created_by)
values ('f7000000-0000-4000-8000-000000000001','f2000000-0000-4000-8000-000000000001','Flows project','f1000000-0000-4000-8000-000000000001');
insert into public.memberships (workspace_id, user_id, role)
values ('f2000000-0000-4000-8000-000000000001','f1000000-0000-4000-8000-000000000002','member');
insert into public.rooms (id, workspace_id, project_id, name, owner_id)
values ('f4000000-0000-4000-8000-000000000001','f2000000-0000-4000-8000-000000000001','f7000000-0000-4000-8000-000000000001','Flows room','f1000000-0000-4000-8000-000000000001');
insert into public.room_participants (room_id, user_id, access, added_by)
values ('f4000000-0000-4000-8000-000000000001','f1000000-0000-4000-8000-000000000002','view','f1000000-0000-4000-8000-000000000001');
insert into public.execution_devices (id, user_id, name, platform, token_hash, status)
values ('f3000000-0000-4000-8000-000000000001','f1000000-0000-4000-8000-000000000001','Flow Mac','macos',repeat('2',64),'active');
insert into public.provider_connections (user_id, device_id, provider, installation, authentication, compatibility)
values ('f1000000-0000-4000-8000-000000000001','f3000000-0000-4000-8000-000000000001','codex','installed','authenticated','supported');
insert into public.ai_user_preferences (user_id, default_device_id, default_provider)
values ('f1000000-0000-4000-8000-000000000001','f3000000-0000-4000-8000-000000000001','codex');

-- A Star (any task in the room) and a finished plan for a flow still marked planning.
insert into public.ai_tasks (id, initiating_user_id, workspace_id, room_id, device_id,
  provider, kind, status, instruction, context_manifest_json, result_json)
values
  ('f6000000-0000-4000-8000-000000000009','f1000000-0000-4000-8000-000000000001','f2000000-0000-4000-8000-000000000001','f4000000-0000-4000-8000-000000000001','f3000000-0000-4000-8000-000000000001','codex','waly_action','queued','Star','{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}', null),
  ('f6000000-0000-4000-8000-000000000001','f1000000-0000-4000-8000-000000000001','f2000000-0000-4000-8000-000000000001','f4000000-0000-4000-8000-000000000001','f3000000-0000-4000-8000-000000000001','codex','design_flow_plan','completed','{"request":"Design onboarding","doc":{"title":"Plan","text":"Private doc"}}','{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}',
   '{"kind":"design_flow_plan","partial":false,"payload":{"flowName":"Onboarding","screens":[{"key":"welcome","name":"Welcome","role":"main","from":null,"purpose":"Greets"}],"links":[]}}');
insert into public.design_flows (id, room_id, name, kind, plan, plan_task_id, status)
values ('f5000000-0000-4000-8000-000000000001','f4000000-0000-4000-8000-000000000001','New flow','design','{"screens":[],"links":[]}','f6000000-0000-4000-8000-000000000001','planning');
insert into public.design_screens (id, room_id, workspace_id, name, state, screen_key, created_by)
values ('f8000000-0000-4000-8000-000000000001','f4000000-0000-4000-8000-000000000001','f2000000-0000-4000-8000-000000000001','Home','built','home','f1000000-0000-4000-8000-000000000001');

set local role authenticated;
select set_config('request.jwt.claim.sub','f1000000-0000-4000-8000-000000000001',true);

-- 1-4: starting a plan
select ok(public.create_design_flow_plan(
  'f4000000-0000-4000-8000-000000000001','f3000000-0000-4000-8000-000000000001','codex',
  '{"request":"Design a checkout flow","doc":null,"existingScreens":[],"existingFlows":[]}'
) ? 'flowId', 'an editor can start a flow plan');
select is((select count(*) from public.design_flows
  where room_id = 'f4000000-0000-4000-8000-000000000001' and status = 'planning' and plan_task_id is not null),
  2::bigint, 'the new flow waits for its plan');
select is((select count(*) from public.ai_tasks
  where room_id = 'f4000000-0000-4000-8000-000000000001' and kind = 'design_flow_plan'),
  2::bigint, 'the requester sees their plan tasks');
select throws_ok($$insert into public.design_flows (room_id, name, kind, plan, status)
  values ('f4000000-0000-4000-8000-000000000001','X','design','{"screens":[],"links":[]}','planning')$$,
  '42501', null, 'flows are written only through the functions');

-- 5-6: reading the finished plan
select is(public.read_design_flow_state('f5000000-0000-4000-8000-000000000001') -> 'planTask' ->> 'state',
  'completed', 'the requester reads the finished plan');
select is(public.read_design_flow_state('f5000000-0000-4000-8000-000000000001') -> 'planTask' -> 'result' ->> 'flowName',
  'Onboarding', 'the plan result comes back whole');

-- 7-11: the main-batch claim
select is((public.start_design_flow_build('f5000000-0000-4000-8000-000000000001', 'main', 'Onboarding',
  '{"screens":[{"key":"home","name":"Home","role":"main","from":null,"purpose":"Plans","samplePath":null},{"key":"welcome","name":"Welcome","role":"main","from":null,"purpose":"Greets","samplePath":null}],"links":[{"from":"home","to":"welcome","label":"Plan A Picnic"}]}',
  'Welcome', 'Build the onboarding flow') ->> 'claimed')::boolean,
  true, 'the first caller claims the build');
select is((public.start_design_flow_build('f5000000-0000-4000-8000-000000000001', 'main', 'Other',
  '{"screens":[],"links":[]}', 'X', 'again') ->> 'taskId')::uuid,
  (select build_task_id from public.design_flows where id = 'f5000000-0000-4000-8000-000000000001'),
  'a second claim returns the same task');
select is((select count(*) from public.ai_tasks
  where room_id = 'f4000000-0000-4000-8000-000000000001' and kind = 'design_screen_generate'),
  1::bigint, 'only one build task was queued');
select results_eq($$select name, status from public.design_flows where id = 'f5000000-0000-4000-8000-000000000001'$$,
  $$values ('Onboarding'::text, 'building'::text)$$, 'the plan is stored and the flow is building');
select throws_ok($$select public.start_design_flow_build('f5000000-0000-4000-8000-000000000001', 'later', null, null, 'X', 'Y')$$,
  'P0001', 'invalid_design_flow_request', 'an unknown batch is rejected');

-- 12-13: the side-batch claim
select is((public.start_design_flow_build('f5000000-0000-4000-8000-000000000001', 'side', 'Onboarding', null,
  'Forgot Password', 'Build the side screens') ->> 'claimed')::boolean, true, 'the side batch is claimed once');
select is((public.start_design_flow_build('f5000000-0000-4000-8000-000000000001', 'side', 'Onboarding', null,
  'Forgot Password', 'Build the side screens') ->> 'claimed')::boolean, false, 'and not twice');

-- 14-18: editing the screen the flow starts from, instead of building another copy
select is((public.start_design_flow_handoff('f5000000-0000-4000-8000-000000000001', 'home',
  'Add a button labeled "Plan A Picnic" with data-meld-action="welcome".') ->> 'claimed')::boolean,
  true, 'the first handoff edits the existing screen');
select is((public.start_design_flow_handoff('f5000000-0000-4000-8000-000000000001', 'home', 'again') ->> 'claimed')::boolean,
  false, 'a second handoff returns the same edit');
select is((
  select generation.screen_id::text
  from public.design_screen_generations as generation
  where generation.task_id = (
    select (flow.plan -> 'handoffs' -> 0 ->> 'taskId')::uuid
    from public.design_flows as flow
    where flow.id = 'f5000000-0000-4000-8000-000000000001'
  )
), 'f8000000-0000-4000-8000-000000000001', 'the edit runs on the screen the room already has');
select is(public.read_design_flow_state('f5000000-0000-4000-8000-000000000001') -> 'handoffs' -> 0 ->> 'state',
  'pending', 'the flow state shows the handoff still running');
select throws_ok($$select public.start_design_flow_handoff('f5000000-0000-4000-8000-000000000001', 'missing', 'Add a button')$$,
  'P0001', 'invalid_design_flow_request', 'a handoff needs a screen in this flow');

-- 19-20: finishing
select lives_ok($$select public.finish_design_flow('f5000000-0000-4000-8000-000000000001', 'ready')$$,
  'a building flow can finish');
select throws_ok($$select public.finish_design_flow('f5000000-0000-4000-8000-000000000001', 'failed')$$,
  'P0001', 'invalid_design_flow_request', 'a ready flow stays ready');

-- 16-19: site flows (Part 3)
select is(jsonb_array_length(public.save_site_flows('f4000000-0000-4000-8000-000000000001','f6000000-0000-4000-8000-000000000009',
  '[{"name":"Shopping","plan":{"screens":[{"key":"/products","name":"Products","role":"main","from":null,"purpose":null,"samplePath":"/products"}],"links":[]}},
    {"name":"Account","plan":{"screens":[{"key":"/account","name":"Account","role":"main","from":null,"purpose":null,"samplePath":"/account"}],"links":[]}}]'
) -> 'flowIds'), 2, 'an editor saves a Star''s site flows');
select lives_ok($$select public.save_site_flows('f4000000-0000-4000-8000-000000000001','f6000000-0000-4000-8000-000000000009',
  '[{"name":"Shopping","plan":{"screens":[{"key":"/products","name":"Products","role":"main","from":null,"purpose":null,"samplePath":"/products"}],"links":[]}}]')$$,
  'saving again replaces them');
select is((select count(*) from public.design_flows
  where star_id = 'f6000000-0000-4000-8000-000000000009' and deleted_at is null),
  1::bigint, 'only the latest site flows are live');
select throws_ok($$select public.save_site_flows('f4000000-0000-4000-8000-000000000001','f6000000-0000-4000-8000-000000000009',
  '[{"name":"No plan"}]')$$, 'P0001', 'invalid_site_flows', 'a flow without a plan is rejected');

-- 20-24: a room viewer
select set_config('request.jwt.claim.sub','f1000000-0000-4000-8000-000000000002',true);
select is((select count(*) from public.design_flows where deleted_at is null),
  3::bigint, 'a room viewer reads the flows');
select is((select count(*) from public.ai_tasks where kind = 'design_flow_plan'),
  0::bigint, 'plan tasks are private to their requester');
select is(public.read_design_flow_state('f5000000-0000-4000-8000-000000000001') -> 'planTask',
  'null'::jsonb, 'a viewer can''t read the plan or its doc');
select throws_ok($$select public.create_design_flow_plan('f4000000-0000-4000-8000-000000000001',
  'f3000000-0000-4000-8000-000000000001','codex','{"request":"x"}')$$,
  'P0001', 'invalid_design_flow_request', 'a viewer can''t start a flow');
select throws_ok($$select public.finish_design_flow('f5000000-0000-4000-8000-000000000001', 'failed')$$,
  'P0001', 'invalid_design_flow_request', 'a viewer can''t change a flow');
select throws_ok($$select public.start_design_flow_handoff('f5000000-0000-4000-8000-000000000001', 'home', 'Add a button')$$,
  'P0001', 'invalid_design_flow_request', 'a viewer can''t edit a screen for a flow');

-- 25-26: someone outside the room
select set_config('request.jwt.claim.sub','f1000000-0000-4000-8000-000000000003',true);
select is(public.read_design_flow_state('f5000000-0000-4000-8000-000000000001'),
  null::jsonb, 'an outsider reads nothing');
select is((select count(*) from public.design_flows), 0::bigint, 'an outsider sees no flows');

select * from finish();
rollback;
