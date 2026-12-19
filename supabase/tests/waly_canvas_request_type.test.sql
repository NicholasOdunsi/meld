-- Canvas edit_full and variations keep html/react files. Markup-only results
-- must not convert a Canvas screen back to legacy storage.

begin;

create extension if not exists pgtap with schema extensions;
select plan(8);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
)
values (
  'aa000000-0000-4000-8000-000000000021','authenticated','authenticated',
  'canvas-request-owner@example.com','',now(),'{}','{}',now(),now()
);
insert into public.workspaces (id, name, created_by)
values ('ab000000-0000-4000-8000-000000000021', 'Canvas Request Workspace', 'aa000000-0000-4000-8000-000000000021');
insert into public.projects (id, workspace_id, name, created_by)
values ('ac000000-0000-4000-8000-000000000021', 'ab000000-0000-4000-8000-000000000021', 'Canvas Request Project', 'aa000000-0000-4000-8000-000000000021');
insert into public.rooms (id, workspace_id, project_id, name, owner_id)
values ('ad000000-0000-4000-8000-000000000021', 'ab000000-0000-4000-8000-000000000021', 'ac000000-0000-4000-8000-000000000021', 'Canvas Request Room', 'aa000000-0000-4000-8000-000000000021');
insert into public.execution_devices (id, user_id, name, platform, token_hash, status)
values ('af000000-0000-4000-8000-000000000021','aa000000-0000-4000-8000-000000000021','Owner Mac','macos',repeat('e',64),'active');
insert into public.provider_connections (user_id, device_id, provider, installation, authentication, compatibility)
values ('aa000000-0000-4000-8000-000000000021','af000000-0000-4000-8000-000000000021','codex','installed','authenticated','supported');
insert into public.ai_user_preferences (user_id, default_device_id, default_provider)
values ('aa000000-0000-4000-8000-000000000021','af000000-0000-4000-8000-000000000021','codex');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000021', true);
create temporary table canvas_home as
select public.create_canvas_screen(
  'ad000000-0000-4000-8000-000000000021', 'Home', 'react',
  '{"App.tsx":"export default function App(){return <main>Home</main>}"}'::jsonb,
  'App.tsx', 'mobile'
) as result;
select public.create_design_screen_request_task((select (result->>'screenId')::uuid from canvas_home), null, 'Design it', null, null, 'edit_full', null);
reset role;

create temporary table restyle_task as
select task_id, screen_id from public.design_screen_generations
where screen_id = (select (result->>'screenId')::uuid from canvas_home);
grant select on restyle_task to authenticated;
grant select on canvas_home to authenticated;


update public.ai_tasks
set status = 'completed',
    result_json = jsonb_build_object(
      'kind', 'design_screen_generate',
      'partial', false,
      'payload', jsonb_build_object(
        'screens', jsonb_build_array(
          jsonb_build_object(
            'screenKey', 'home',
            'name', 'Home',
            'formFactor', 'mobile',
            'markup', '',
            'styles', '',
            'script', null,
            'actions', '[]'::jsonb,
            'sourceKind', 'react',
            'entry', 'App.tsx',
            'files', '{"App.tsx":"export default function App(){return <main>Dark home</main>}"}'::jsonb
          )
        )
      )
    )
where id = (select task_id from restyle_task);

select is(
  (select source_kind from public.design_screen_versions
    where id = (select current_version_id from public.design_screens where id = (select screen_id from restyle_task))),
  'react',
  'edit_full keeps a Canvas screen as react source'
);
select is(
  (select files ->> 'App.tsx' from public.design_screen_versions
    where id = (select current_version_id from public.design_screens where id = (select screen_id from restyle_task))),
  'export default function App(){return <main>Dark home</main>}',
  'edit_full writes the rewritten Canvas files'
);

set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000021', true);
select public.create_design_screen_request_task((select screen_id from restyle_task), null, 'Design it', null, null, 'edit_full', null);
reset role;

create temporary table markup_task as
select task_id from public.design_screen_generations
where screen_id = (select screen_id from restyle_task)
  and task_id <> (select task_id from restyle_task);
grant select on markup_task to authenticated;


update public.ai_tasks
set status = 'completed',
    result_json = jsonb_build_object(
      'kind', 'design_screen_generate',
      'partial', false,
      'payload', jsonb_build_object(
        'screens', jsonb_build_array(
          jsonb_build_object(
            'screenKey', 'home',
            'name', 'Home',
            'formFactor', 'mobile',
            'markup', '<main>Legacy</main>',
            'styles', '',
            'script', null,
            'actions', '[]'::jsonb
          )
        )
      )
    )
where id = (select task_id from markup_task);

select is(
  (select source_kind from public.design_screen_versions
    where id = (select current_version_id from public.design_screens where id = (select screen_id from restyle_task))),
  'react',
  'a markup-only restyle does not convert a Canvas screen to legacy'
);

set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000021', true);
select public.create_design_screen_request_task((select screen_id from restyle_task), null, 'Design it', null, null, 'variations', 2);
reset role;

create temporary table variation_task as
select task_id from public.design_screen_generations
where screen_id = (select screen_id from restyle_task)
  and task_id not in (select task_id from restyle_task union select task_id from markup_task);
grant select on variation_task to authenticated;

create temporary table source_before as
select current_version_id from public.design_screens
where id = (select screen_id from restyle_task);


update public.ai_tasks
set status = 'completed',
    result_json = jsonb_build_object(
      'kind', 'design_screen_generate',
      'partial', false,
      'payload', jsonb_build_object(
        'screens', jsonb_build_array(
          jsonb_build_object(
            'screenKey', 'home-a',
            'name', 'Home A',
            'formFactor', 'mobile',
            'markup', '',
            'styles', '',
            'script', null,
            'actions', '[]'::jsonb,
            'sourceKind', 'react',
            'entry', 'App.tsx',
            'files', '{"App.tsx":"export default function App(){return <main>A</main>}"}'::jsonb
          ),
          jsonb_build_object(
            'screenKey', 'home-b',
            'name', 'Home B',
            'formFactor', 'mobile',
            'markup', '',
            'styles', '',
            'script', null,
            'actions', '[]'::jsonb,
            'sourceKind', 'react',
            'entry', 'App.tsx',
            'files', '{"App.tsx":"export default function App(){return <main>B</main>}"}'::jsonb
          )
        )
      )
    )
where id = (select task_id from variation_task);

select is(
  (select current_version_id from public.design_screens where id = (select screen_id from restyle_task)),
  (select current_version_id from source_before),
  'Canvas variations leave the source screen untouched'
);
select is(
  (select count(*)::integer from public.design_screens
    where room_id = 'ad000000-0000-4000-8000-000000000021' and deleted_at is null),
  3,
  'Canvas variations insert the new screens beside the source'
);
select is(
  (select count(*)::integer from public.design_screens as screen
    join public.design_screen_versions as version on version.id = screen.current_version_id
    where screen.room_id = 'ad000000-0000-4000-8000-000000000021'
      and screen.id <> (select screen_id from restyle_task)
      and version.source_kind = 'react'
      and version.files ? 'App.tsx'),
  2,
  'Canvas variations produce file-based new screens'
);
select is(
  (select files ->> 'App.tsx' from public.design_screen_versions
    where id = (select current_version_id from public.design_screens where screen_key = 'home-a')),
  'export default function App(){return <main>A</main>}',
  'a Canvas variation keeps its generated files'
);
set local role authenticated;
select set_config('request.jwt.claim.sub', 'aa000000-0000-4000-8000-000000000021', true);
select isnt(
  (select screen_id from public.get_design_screen_generation((select task_id from variation_task))),
  (select screen_id from restyle_task),
  'the generation poller sees a new Canvas variation, not the source'
);
reset role;

select * from finish();
rollback;
