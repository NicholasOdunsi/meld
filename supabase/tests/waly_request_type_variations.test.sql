-- Variations never overwrite the source screen. Chat edits of an existing
-- screen reuse that screen instead of creating a new one.

begin;

create extension if not exists pgtap with schema extensions;
select plan(16);

select has_column(
  'public'::name, 'design_screen_generations'::name, 'request_type'::name,
  'design_screen_generations.request_type exists'::text
);
select has_function('public', 'create_design_screen_request_task',
  array['uuid', 'ai_provider', 'text', 'text', 'jsonb', 'text', 'integer']);
select ok(
  not has_function_privilege('authenticated', 'public.set_design_generation_request(uuid, text, integer)', 'execute'),
  'the request type can only be set in the transaction that queues the task'
);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values (
  'aa000000-0000-4000-8000-000000000011','authenticated','authenticated',
  'variations-owner@example.com','',now(),'{}','{}',now(),now()
);
insert into public.workspaces (id, name, created_by)
values ('ab000000-0000-4000-8000-000000000011', 'Variations Workspace', 'aa000000-0000-4000-8000-000000000011');
insert into public.projects (id, workspace_id, name, created_by)
values ('ac000000-0000-4000-8000-000000000011', 'ab000000-0000-4000-8000-000000000011', 'Variations Project', 'aa000000-0000-4000-8000-000000000011');
insert into public.rooms (id, workspace_id, project_id, name, owner_id)
values ('ad000000-0000-4000-8000-000000000011', 'ab000000-0000-4000-8000-000000000011', 'ac000000-0000-4000-8000-000000000011', 'Variations Room', 'aa000000-0000-4000-8000-000000000011');
insert into public.design_screens (id, room_id, workspace_id, name, created_by)
values ('ae000000-0000-4000-8000-000000000011', 'ad000000-0000-4000-8000-000000000011', 'ab000000-0000-4000-8000-000000000011', 'Home', 'aa000000-0000-4000-8000-000000000011');
insert into public.execution_devices (id, user_id, name, platform, token_hash, status)
values ('af000000-0000-4000-8000-000000000011','aa000000-0000-4000-8000-000000000011','Owner Mac','macos',repeat('d',64),'active');
insert into public.provider_connections (user_id, device_id, provider, installation, authentication, compatibility)
values ('aa000000-0000-4000-8000-000000000011','af000000-0000-4000-8000-000000000011','codex','installed','authenticated','supported');
insert into public.ai_user_preferences (user_id, default_device_id, default_provider)
values ('aa000000-0000-4000-8000-000000000011','af000000-0000-4000-8000-000000000011','codex');

insert into public.design_screen_versions (
  id, screen_id, room_id, markup, styles, actions_json, created_by, promoted
)
values (
  'b1000000-0000-4000-8000-000000000011',
  'ae000000-0000-4000-8000-000000000011',
  'ad000000-0000-4000-8000-000000000011',
  '<main>Home</main>', '', '[]'::jsonb,
  'aa000000-0000-4000-8000-000000000011', true
);
update public.design_screens
set current_version_id = 'b1000000-0000-4000-8000-000000000011', screen_key = 'home'
where id = 'ae000000-0000-4000-8000-000000000011';

set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000011', true);
select public.create_design_screen_request_task('ae000000-0000-4000-8000-000000000011', null, 'Design it', null, null, 'variations', 2);
reset role;

create temporary table task_ref as
select task_id from public.design_screen_generations
where screen_id = 'ae000000-0000-4000-8000-000000000011';
grant select on task_ref to authenticated;

select is(
  (select request_type || ':' || variation_count from public.design_screen_generations
    where task_id = (select task_id from task_ref)),
  'variations:2',
  'the task is typed as soon as it is queued'
);


update public.ai_tasks
set status = 'completed',
    result_json = jsonb_build_object(
      'kind', 'design_screen_generate',
      'partial', false,
      'payload', jsonb_build_object(
        'screens', jsonb_build_array(
          jsonb_build_object('screenKey', 'home-a', 'name', 'Home A', 'formFactor', 'mobile', 'markup', '<main>A</main>', 'styles', '', 'script', null, 'actions', '[]'::jsonb),
          jsonb_build_object('screenKey', 'home', 'name', 'Home B', 'formFactor', 'mobile', 'markup', '<main>B</main>', 'styles', '', 'script', null, 'actions', '[]'::jsonb)
        )
      )
    )
where id = (select task_id from task_ref);

select is(
  (select current_version_id from public.design_screens where id = 'ae000000-0000-4000-8000-000000000011'),
  'b1000000-0000-4000-8000-000000000011'::uuid,
  'variations leave the source screen version untouched'
);
select is(
  (select count(*)::integer from public.design_screens
    where room_id = 'ad000000-0000-4000-8000-000000000011' and deleted_at is null),
  3,
  'variations insert the new screens beside the source'
);
select is(
  (select screen_key from public.design_screens where id = 'ae000000-0000-4000-8000-000000000011'),
  'home',
  'a variation that reuses the source key becomes a new screen and the source keeps its key'
);
select is(
  (select count(*)::integer from public.design_screen_versions
    where originating_task_id = (select task_id from task_ref)
      and screen_id <> 'ae000000-0000-4000-8000-000000000011'),
  2,
  'every variation is a new screen version'
);
set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000011', true);
select isnt(
  (select screen_id from public.get_design_screen_generation((select task_id from task_ref))),
  'ae000000-0000-4000-8000-000000000011'::uuid,
  'the generation poller sees a new variation screen, not the source'
);
reset role;

insert into public.ai_tasks (id, initiating_user_id, workspace_id, room_id, device_id,
  provider, kind, status, instruction, context_manifest_json)
values ('c1000000-0000-4000-8000-000000000011',
  'aa000000-0000-4000-8000-000000000011',
  'ab000000-0000-4000-8000-000000000011',
  'ad000000-0000-4000-8000-000000000011',
  'af000000-0000-4000-8000-000000000011',
  'codex', 'room_reply', 'completed', 'Reply',
  '{"messageIds":[],"attachmentIds":[],"evidenceIds":[],"decisionIds":[]}');
insert into public.messages (id, room_id, client_id, author_id, author_type, initiated_by,
  ai_task_id, provider, body, proposed_action)
values ('be000000-0000-4000-8000-000000000011',
  'ad000000-0000-4000-8000-000000000011',
  'bf000000-0000-4000-8000-000000000011', null, 'product_agent',
  'aa000000-0000-4000-8000-000000000011',
  'c1000000-0000-4000-8000-000000000011', 'codex', 'I will update Home.',
  '{"kind":"design_screen","instruction":"Make the header smaller","name":"Home","screenId":"ae000000-0000-4000-8000-000000000011","requestType":"edit_scoped","variationCount":null}');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000011', true);
select is(
  (public.start_design_proposal('be000000-0000-4000-8000-000000000011', 'Make the header smaller') ->> 'screenId'),
  'ae000000-0000-4000-8000-000000000011',
  'a chat edit targets the existing screen'
);
reset role;
select is(
  (select generation.request_type from public.design_proposal_handoffs as handoff
    join public.design_screen_generations as generation on generation.task_id = handoff.task_id
    where handoff.message_id = 'be000000-0000-4000-8000-000000000011'),
  'edit_scoped',
  'the chat edit keeps its request type'
);

-- Variations with nothing selected start from a fresh screen. The first
-- variation fills it, so there are N screens and no empty placeholder.
set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000011', true);
create temporary table fresh as
select (public.create_design_screen('ad000000-0000-4000-8000-000000000011', 'Screen')).id as screen_id;
create temporary table fresh_task as
select public.create_design_screen_request_task(
  (select screen_id from fresh), null, '3 designs for a login page', null, null, 'variations', 3
) ->> 'id' as task_id;
reset role;
update public.ai_tasks
set status = 'completed',
    result_json = jsonb_build_object('kind', 'design_screen_generate', 'partial', false,
      'payload', jsonb_build_object('screens', jsonb_build_array(
        jsonb_build_object('screenKey', 'login-a', 'name', 'Login A', 'markup', '<main>A</main>', 'styles', '', 'script', null, 'actions', '[]'::jsonb),
        jsonb_build_object('screenKey', 'login-b', 'name', 'Login B', 'markup', '<main>B</main>', 'styles', '', 'script', null, 'actions', '[]'::jsonb),
        jsonb_build_object('screenKey', 'login-c', 'name', 'Login C', 'markup', '<main>C</main>', 'styles', '', 'script', null, 'actions', '[]'::jsonb))))
where id = (select task_id::uuid from fresh_task);
select is(
  (select count(distinct screen_id)::integer from public.design_screen_versions
    where originating_task_id = (select task_id::uuid from fresh_task)),
  3,
  'variations with nothing selected make N screens'
);
select ok(
  (select current_version_id is not null and name = 'Login A' from public.design_screens where id = (select screen_id from fresh)),
  'the first variation fills the fresh screen instead of leaving an empty placeholder'
);

-- A document request never builds screens, even if a worker returns some.
update public.ai_tasks set status = 'cancelled'
where kind = 'design_screen_generate' and status in ('queued','waiting_for_device','ready_to_run','running');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000011', true);
select throws_ok(
  $$select public.create_design_screen_request_task('ae000000-0000-4000-8000-000000000011', null, 'Write a doc', null, null, 'document', null)$$,
  'P0001', 'Invalid request type', 'a document request cannot queue screen work'
);
create temporary table doc_task as
select public.create_design_screen_request_task(
  'ae000000-0000-4000-8000-000000000011', null, 'Write a doc', null, null, 'create_screen', null
) ->> 'id' as task_id;
reset role;
update public.design_screen_generations set request_type = 'document'
where task_id = (select task_id::uuid from doc_task);
create temporary table screens_before as
select count(*)::integer as n from public.design_screens where room_id = 'ad000000-0000-4000-8000-000000000011';
update public.ai_tasks
set status = 'completed',
    result_json = jsonb_build_object('kind', 'design_screen_generate', 'partial', false,
      'payload', jsonb_build_object('screens', jsonb_build_array(
        jsonb_build_object('screenKey', 'doc', 'name', 'Doc', 'markup', '<main>Doc</main>', 'styles', '', 'script', null, 'actions', '[]'::jsonb))))
where id = (select task_id::uuid from doc_task);
select is(
  (select count(*)::integer from public.design_screen_versions where originating_task_id = (select task_id::uuid from doc_task)),
  0,
  'a document request produces no screen versions'
);
select is(
  (select count(*)::integer from public.design_screens where room_id = 'ad000000-0000-4000-8000-000000000011'),
  (select n from screens_before),
  'a document request produces no screens'
);

select * from finish();
rollback;
