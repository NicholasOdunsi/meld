-- Variations never overwrite the source screen. Chat edits of an existing
-- screen reuse that screen instead of creating a new one.

begin;

create extension if not exists pgtap with schema extensions;
select plan(6);

select has_column(
  'public'::name, 'design_screen_generations'::name, 'request_type'::name,
  'design_screen_generations.request_type exists'::text
);
select has_function('public', 'set_design_generation_request', array['uuid', 'text', 'integer']);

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

set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000011', true);
select public.create_design_screen_generate_task('ae000000-0000-4000-8000-000000000011');

reset role;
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
set current_version_id = 'b1000000-0000-4000-8000-000000000011'
where id = 'ae000000-0000-4000-8000-000000000011';

create temporary table task_ref as
select task_id from public.design_screen_generations
where screen_id = 'ae000000-0000-4000-8000-000000000011';
grant select on task_ref to authenticated;

set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000011', true);
select public.set_design_generation_request((select task_id from task_ref), 'variations', 2);
reset role;

update public.ai_tasks
set status = 'completed',
    result_json = jsonb_build_object(
      'kind', 'design_screen_generate',
      'partial', false,
      'payload', jsonb_build_object(
        'screens', jsonb_build_array(
          jsonb_build_object('screenKey', 'home-a', 'name', 'Home A', 'formFactor', 'mobile', 'markup', '<main>A</main>', 'styles', '', 'script', null, 'actions', '[]'::jsonb),
          jsonb_build_object('screenKey', 'home-b', 'name', 'Home B', 'formFactor', 'mobile', 'markup', '<main>B</main>', 'styles', '', 'script', null, 'actions', '[]'::jsonb)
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

select * from finish();
rollback;
