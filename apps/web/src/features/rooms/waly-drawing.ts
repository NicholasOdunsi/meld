"use server";

import { WalyDrawingResultSchema } from "@meld/contracts";
import { z } from "zod";
import { createClient } from "@/lib/supabase/server";
import { queueWalyTask } from "./waly-task-queue";

const ID = z.string().uuid();
const Request = z.object({ roomId: ID, instruction: z.string().trim().min(1).max(5_000) });
const FAILURE = { status: "error", message: "Waly couldn’t finish the drawing. Try again." } as const;

export async function startWalyDrawing(input: unknown) {
  const parsed = Request.safeParse(input);
  if (!parsed.success) return FAILURE;
  const task = await queueWalyTask("waly_drawing", parsed.data.roomId, parsed.data.instruction);
  if (task.status === "forbidden") {
    return { status: "error", message: "You need edit access to draw on this Canvas." } as const;
  }
  if (task.status === "offline") {
    return { status: "error", message: "Connect an agent on your Mac to have Waly draw on Canvas." } as const;
  }
  return task.status === "queued" ? task : FAILURE;
}

const Result = z.discriminatedUnion("status", [
  z.object({ status: z.literal("pending") }),
  z.object({ status: z.literal("ready"), drawing: WalyDrawingResultSchema }),
  z.object({ status: z.literal("failed") }),
]);

export async function readWalyDrawing(roomId: string, taskId: string) {
  if (!ID.safeParse(roomId).success || !ID.safeParse(taskId).success) return FAILURE;
  try {
    const supabase = await createClient(new Headers());
    const { data, error } = await supabase.rpc("read_waly_drawing_result", {
      target_room_id: roomId,
      target_task_id: taskId,
    });
    const result = Result.safeParse(data);
    return error || !result.success || result.data.status === "failed" ? FAILURE : result.data;
  } catch {
    return FAILURE;
  }
}
