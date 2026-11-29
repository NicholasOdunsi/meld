alter type public.ai_task_kind add value if not exists 'waly_action';

create function public.read_waly_action_result(target_task_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select task.result_json -> 'payload'
  from public.ai_tasks as task
  where task.id = target_task_id
    and task.kind::text = 'waly_action'
    and task.status = 'completed'
    and task.result_json ->> 'kind' = 'waly_action'
    and task.result_json ->> 'partial' = 'false'
    and task.initiating_user_id = (select auth.uid())
    and public.is_room_participant(task.room_id);
$$;

revoke all on function public.read_waly_action_result(uuid) from public, anon, service_role;
grant execute on function public.read_waly_action_result(uuid) to authenticated;
