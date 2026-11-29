import "server-only";

import { z } from "zod";
import { resolveAgentReadiness } from "@/features/ai/agent-readiness";
import { createClient } from "@/lib/supabase/server";

type TaskQueueResult =
  | { status: "queued"; taskId: string }
  | { status: "offline" | "forbidden" }
  | { status: "failed" };

export async function queueWalyTask(
  kind: "waly_doc" | "waly_drawing",
  roomId: string,
  instruction: string,
): Promise<TaskQueueResult> {
  try {
    const supabase = await createClient(new Headers());
    if (kind === "waly_drawing") {
      const { data, error } = await supabase.rpc("can_edit_room", { target_room: roomId });
      if (error || data !== true) return { status: "forbidden" };
    }
    const readiness = await resolveAgentReadiness(supabase);
    if (!readiness.ready) return { status: "offline" };
    const selected = readiness.providers.find((item) => item.provider === readiness.defaultProvider);
    if (!selected) return { status: "offline" };
    const { data, error } = await supabase.rpc("create_ai_task", {
      target_room_id: roomId,
      target_device_id: selected.deviceId,
      target_provider: selected.provider,
      target_kind: kind,
      target_instruction: instruction,
      target_manifest: { messageIds: [], attachmentIds: [], evidenceIds: [], decisionIds: [] },
    });
    const task = z.object({ id: z.string().uuid() }).safeParse(data);
    return error || !task.success ? { status: "failed" } : { status: "queued", taskId: task.data.id };
  } catch {
    return { status: "failed" };
  }
}
