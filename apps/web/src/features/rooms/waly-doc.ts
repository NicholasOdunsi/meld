"use server";

import { MAX_INSTRUCTION_CHARS, WalyDocResultSchema, type WalyDocResult } from "@meld/contracts";
import { z } from "zod";
import { queueWalyTask } from "./waly-task-queue";
import { createClient } from "@/lib/supabase/server";

const ID = z.string().uuid();
const Request = z.object({
  roomId: ID,
  request: z.string().trim().min(1).max(5_000),
  project: z.string().max(200),
  current: z.object({
    title: z.string(),
    markdown: z.string(),
    html: z.string().optional(),
  }).optional(),
});

export type WalyDocStatus =
  | { status: "queued"; taskId: string }
  | { status: "pending" }
  | { status: "ready"; document: WalyDocResult }
  | { status: "error"; message: string };

const FAILURE = { status: "error", message: "Waly couldn’t finish the document. Try again." } as const;

export async function startWalyDoc(input: unknown): Promise<WalyDocStatus> {
  const parsed = Request.safeParse(input);
  if (!parsed.success) return FAILURE;
  const { roomId, ...request } = parsed.data;
  const instruction = JSON.stringify(request);
  if (instruction.length > MAX_INSTRUCTION_CHARS) {
    return { status: "error", message: "This draft is too long for Waly to revise in one pass." };
  }
  const task = await queueWalyTask("waly_doc", roomId, instruction);
  if (task.status === "offline") {
    return { status: "error", message: "Connect an agent on your Mac to have Waly write in Docs." };
  }
  return task.status === "queued" ? task : FAILURE;
}

const Result = z.discriminatedUnion("status", [
  z.object({ status: z.literal("pending") }),
  z.object({ status: z.literal("ready"), document: WalyDocResultSchema }),
  z.object({ status: z.literal("failed") }),
]);

export async function readWalyDoc(roomId: string, taskId: string): Promise<WalyDocStatus> {
  if (!ID.safeParse(roomId).success || !ID.safeParse(taskId).success) return FAILURE;
  try {
    const supabase = await createClient(new Headers());
    const { data, error } = await supabase.rpc("read_waly_doc_result", {
      target_room_id: roomId,
      target_task_id: taskId,
    });
    const result = Result.safeParse(data);
    return error || !result.success || result.data.status === "failed" ? FAILURE : result.data;
  } catch {
    return FAILURE;
  }
}
