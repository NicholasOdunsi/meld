alter type public.ai_task_kind add value if not exists 'waly_doc';

-- Waly can quote private local text in the prompt or draft. Keep it and the derived
-- result out of room-wide task reads, including attempts and events.
create policy "Waly tasks are private to their requester"
on public.ai_tasks as restrictive for select to authenticated
using (kind::text not in ('waly_action', 'waly_doc') or initiating_user_id = (select auth.uid()));

create function public.read_waly_doc_result(target_task_id uuid, target_room_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select case
    when task.status in ('queued', 'waiting_for_device', 'ready_to_run', 'running')
      then jsonb_build_object('status', 'pending')
    when task.status = 'completed'
      and task.result_json ->> 'kind' = 'waly_doc'
      and task.result_json ->> 'partial' = 'false'
      then jsonb_build_object('status', 'ready', 'document', task.result_json -> 'payload')
    else jsonb_build_object('status', 'failed')
  end
  from public.ai_tasks as task
  where task.id = target_task_id
    and task.room_id = target_room_id
    and task.kind::text = 'waly_doc'
    and task.initiating_user_id = (select auth.uid())
    and public.is_room_participant(task.room_id);
$$;

revoke all on function public.read_waly_doc_result(uuid, uuid) from public, anon, service_role;
grant execute on function public.read_waly_doc_result(uuid, uuid) to authenticated;
