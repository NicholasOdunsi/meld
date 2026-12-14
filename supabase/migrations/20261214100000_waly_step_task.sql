-- Waly plans a short list of steps (spec 2026-12-14). Older Mac apps keep using waly_action.
-- The new value is compared as text here, so this file can add it and read it in one migration.

alter type public.ai_task_kind add value if not exists 'waly_step';

-- The plan carries the project snapshot, which can include private docs.
alter policy "Waly tasks are private to their requester"
on public.ai_tasks to authenticated
using (kind::text not in ('waly_action', 'waly_doc', 'waly_drawing', 'design_flow_plan', 'waly_step')
  or initiating_user_id = (select auth.uid()));

create function public.read_waly_step_result(target_task_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select task.result_json -> 'payload'
  from public.ai_tasks as task
  where task.id = target_task_id
    and task.kind::text = 'waly_step'
    and task.status = 'completed'
    and task.result_json ->> 'kind' = 'waly_step'
    and task.result_json ->> 'partial' = 'false'
    and task.initiating_user_id = (select auth.uid())
    and public.is_room_participant(task.room_id);
$$;

revoke all on function public.read_waly_step_result(uuid) from public, anon, service_role;
grant execute on function public.read_waly_step_result(uuid) to authenticated;
