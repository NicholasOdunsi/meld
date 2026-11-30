begin;
create extension if not exists pgtap with schema extensions;
select plan(17);

insert into auth.users (id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values
  ('e1000000-0000-4000-8000-000000000001','authenticated','authenticated','grok-owner@example.com','',now(),'{}','{}',now(),now()),
  ('e1000000-0000-4000-8000-000000000002','authenticated','authenticated','grok-nodevice@example.com','',now(),'{}','{}',now(),now());
insert into public.execution_devices(id,user_id,name,platform,token_hash,status)
values ('e5000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000001','Mac','macos',repeat('e',64),'active');

select has_function('public','set_build_preference',array['uuid','ai_provider','text'],'set_build_preference exists');
select has_function('public','list_ai_connections',array['uuid'],'list_ai_connections exists');
select ok(not has_function_privilege('anon','public.set_build_preference(uuid,public.ai_provider,text)','EXECUTE')
  and not has_function_privilege('authenticated','public.set_build_preference(uuid,public.ai_provider,text)','EXECUTE'),
  'browser roles cannot set build preference');
select ok(not has_function_privilege('anon','public.list_ai_connections(uuid)','EXECUTE')
  and not has_function_privilege('authenticated','public.list_ai_connections(uuid)','EXECUTE'),
  'browser roles cannot list AI connections');
select ok(has_function_privilege('service_role','public.set_build_preference(uuid,public.ai_provider,text)','EXECUTE')
  and has_function_privilege('service_role','public.list_ai_connections(uuid)','EXECUTE'),
  'service role can call both');
select ok('grok' = any(enum_range(null::public.ai_provider)::text[]), 'ai_provider has grok');
select ok('opencode' = any(enum_range(null::public.ai_provider)::text[]), 'ai_provider has opencode');

select lives_ok($$select public.upsert_provider_connections('e5000000-0000-4000-8000-000000000001',
  '[{"provider":"claude","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"},
    {"provider":"codex","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"},
    {"provider":"deepseek","installation":"installed","version":null,"authentication":"authenticated","compatibility":"supported"},
    {"provider":"grok","installation":"installed","version":"1.0.77","authentication":"authenticated","compatibility":"supported","models":["grok-build"],"defaultModel":"grok-build"},
    {"provider":"opencode","installation":"installed","version":"1.15.13","authentication":"authenticated","compatibility":"supported"}]'::jsonb)$$,
  'five provider statuses are accepted');
select throws_ok($$select public.upsert_provider_connections('e5000000-0000-4000-8000-000000000001',
  '[{"provider":"claude","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"},
    {"provider":"codex","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"},
    {"provider":"deepseek","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"},
    {"provider":"grok","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"},
    {"provider":"opencode","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"},
    {"provider":"claude","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"}]'::jsonb)$$,
  'P0001','invalid_provider_connections','a sixth status is rejected');
select throws_ok($$select public.upsert_provider_connections('e5000000-0000-4000-8000-000000000001',
  '[{"provider":"gemini","installation":"installed","version":"1","authentication":"authenticated","compatibility":"supported"}]'::jsonb)$$,
  'P0001','invalid_provider_connections','unknown providers are rejected');

select is(public.list_ai_connections('e1000000-0000-4000-8000-000000000001') -> 'preferredProvider','null'::jsonb,
  'no preference initially');
select is(jsonb_array_length(public.list_ai_connections('e1000000-0000-4000-8000-000000000001') -> 'providers'),5,
  'lists all five providers');
select lives_ok($$select public.set_build_preference('e1000000-0000-4000-8000-000000000001','grok','grok-build')$$,
  'preference can be set');
select is(public.list_ai_connections('e1000000-0000-4000-8000-000000000001') ->> 'preferredProvider','grok',
  'preferred provider is returned');
select throws_ok($$select public.set_build_preference('e1000000-0000-4000-8000-000000000001','deepseek',null)$$,
  '23514',null,'content-only providers cannot be a build preference');
select throws_ok($$select public.set_build_preference('e1000000-0000-4000-8000-000000000002','grok','grok-build')$$,
  'P0001','no_active_device','a user without a device cannot set a preference');
select is(public.list_ai_connections('e1000000-0000-4000-8000-000000000002') -> 'deviceId','null'::jsonb,
  'a user without a device has no deviceId');

select * from finish();
rollback;
