"use server";

import { WalyStepResultSchema, type Provider, type WalyStepResult } from "@meld/contracts";
import { z } from "zod";
import { resolveAgentReadiness } from "@/features/ai/agent-readiness";
import { cancelAITask } from "@/features/ai/task-service";
import { createClient } from "@/lib/supabase/server";

const HistoryItem = z.object({
  tool: z.string().max(40),
  ok: z.boolean(),
  detail: z.string().max(12_000),
}).strict();

const Input = z.object({
  roomId: z.string().uuid(),
  request: z.string().trim().min(1).max(10_000),
  snapshot: z.string().max(16_000),
  history: z.array(HistoryItem).max(12),
});

// Keep in step with the connector's waly_step timeout and the Mac's bridge race.
const DEADLINE_MS = 30_000;
const POLL_MS = 400;
const MAX_INSTRUCTION = 20_000;

type StepInput = z.infer<typeof Input>;

/** The task instruction, trimmed until it fits the 20_000 character column. */
export function walyStepInstruction(input: StepInput): string | null {
  let snapshot = input.snapshot;
  let history = input.history.map((item) => ({ ...item }));
  const build = () => JSON.stringify({ request: input.request, snapshot, history });
  let text = build();
  while (text.length > MAX_INSTRUCTION && snapshot.length > 4_000) {
    snapshot = snapshot.slice(0, Math.max(4_000, snapshot.length - 500));
    text = build();
  }
  while (text.length > MAX_INSTRUCTION && history.some((item) => item.detail.length > 200)) {
    const longest = history.reduce((best, item, index) => (
      item.detail.length > history[best].detail.length ? index : best
    ), 0);
    history[longest] = {
      ...history[longest],
      detail: history[longest].detail.slice(0, Math.max(200, history[longest].detail.length - 500)),
    };
    text = build();
  }
  while (text.length > MAX_INSTRUCTION && history.length > 0) {
    history = history.slice(1);
    text = build();
  }
  if (text.length > MAX_INSTRUCTION) return null;
  return text;
}

export async function routeWalyStep(input: unknown): Promise<WalyStepResult | null> {
  const parsed = Input.safeParse(input);
  if (!parsed.success) return null;
  const instruction = walyStepInstruction(parsed.data);
  if (!instruction) return null;
  const deadline = Date.now() + DEADLINE_MS;
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      plan(parsed.data.roomId, instruction, deadline),
      new Promise<null>((resolve) => { timer = setTimeout(() => resolve(null), DEADLINE_MS); }),
    ]);
  } catch {
    return null;
  } finally {
    clearTimeout(timer);
  }
}

async function plan(roomId: string, instruction: string, deadline: number): Promise<WalyStepResult | null> {
  const supabase = await createClient(new Headers());
  const readiness = await resolveAgentReadiness(supabase);
  if (!readiness.ready || Date.now() >= deadline) return null;
  const selected = readiness.providers.find((item) => item.provider === readiness.defaultProvider);
  if (!selected) return null;
  const created = await supabase.rpc("create_ai_task", {
    target_room_id: roomId,
    target_device_id: selected.deviceId,
    target_provider: selected.provider as Provider,
    target_kind: "waly_step",
    target_instruction: instruction,
    target_manifest: { messageIds: [], attachmentIds: [], evidenceIds: [], decisionIds: [] },
  });
  const task = z.object({ id: z.string().uuid() }).safeParse(created.data);
  if (created.error || !task.success) return null;

  let settled = false;
  try {
    while (Date.now() < deadline) {
      const { data, error } = await supabase.rpc("read_waly_step_result", { target_task_id: task.data.id });
      if (error || Date.now() >= deadline) break;
      if (data !== null) {
        settled = true;
        const result = WalyStepResultSchema.safeParse(data);
        return result.success ? result.data : null;
      }
      await new Promise((resolve) => setTimeout(resolve, Math.min(POLL_MS, Math.max(0, deadline - Date.now()))));
    }
    return null;
  } finally {
    if (!settled) void cancelAITask(supabase, task.data.id).catch(() => {});
  }
}
