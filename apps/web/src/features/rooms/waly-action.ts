"use server";

import { WalyActionResultSchema, type Provider, type WalyActionResult } from "@meld/contracts";
import { z } from "zod";
import { resolveAgentReadiness } from "@/features/ai/agent-readiness";
import { cancelAITask } from "@/features/ai/task-service";
import { createClient } from "@/lib/supabase/server";

const Input = z.object({
  roomId: z.string().uuid(),
  transcript: z.string().trim().min(1).max(10_000),
  context: z.string().max(10_000),
});
// Codex and Claude run on the owner's Mac and take 10–20 s to start and answer even a
// one-line question, so a shorter wait cancels every request and Waly never acts.
// Keep in step with the connector's waly_action timeout and the Mac's bridge race.
const DEADLINE_MS = 30_000;
const POLL_MS = 400;

type Choice = "site_to_canvas" | "ask" | "fallback" | WalyActionResult;

export async function routeWalyAction(input: unknown): Promise<Choice> {
  const parsed = Input.safeParse(input);
  if (!parsed.success) return "fallback";
  const deadline = Date.now() + DEADLINE_MS;
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      classify(parsed.data, deadline),
      new Promise<Choice>((resolve) => { timer = setTimeout(() => resolve("fallback"), DEADLINE_MS); }),
    ]);
  } catch {
    return "fallback";
  } finally {
    clearTimeout(timer);
  }
}

async function classify({ roomId, transcript, context }: z.infer<typeof Input>, deadline: number): Promise<Choice> {
  const supabase = await createClient(new Headers());
  const readiness = await resolveAgentReadiness(supabase);
  if (!readiness.ready || Date.now() >= deadline) return "fallback";
  const selected = readiness.providers.find((item) => item.provider === readiness.defaultProvider);
  if (!selected) return "fallback";
  const created = await supabase.rpc("create_ai_task", {
    target_room_id: roomId,
    target_device_id: selected.deviceId,
    target_provider: selected.provider as Provider,
    target_kind: "waly_action",
    target_instruction: JSON.stringify({ message: transcript, workspace: context }),
    target_manifest: { messageIds: [], attachmentIds: [], evidenceIds: [], decisionIds: [] },
  });
  const task = z.object({ id: z.string().uuid() }).safeParse(created.data);
  if (created.error || !task.success) return "fallback";

  let settled = false;
  try {
    while (Date.now() < deadline) {
      const { data, error } = await supabase.rpc("read_waly_action_result", { target_task_id: task.data.id });
      if (error || Date.now() >= deadline) break;
      if (data !== null) {
        settled = true;
        const result = WalyActionResultSchema.safeParse(data);
        if (!result.success || result.data.action === "answer") return "fallback";
        if (result.data.action === "site_to_canvas") return result.data.confidence >= 0.7 ? "site_to_canvas" : "ask";
        return result.data;
      }
      await new Promise((resolve) => setTimeout(resolve, Math.min(POLL_MS, Math.max(0, deadline - Date.now()))));
    }
    return "fallback";
  } finally {
    if (!settled) void cancelAITask(supabase, task.data.id).catch(() => {});
  }
}
