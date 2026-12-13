"use server";

import { StoredFlowPlanSchema } from "@meld/contracts";
import { z } from "zod";
import { isRoomFakeEnabled } from "@/features/rooms/e2e-gate";
import { createClient } from "@/lib/supabase/server";
import type { StreamFlow } from "./bridge";

const Row = z.object({
  id: z.string().uuid(),
  name: z.string(),
  kind: z.enum(["design", "site"]),
  status: z.enum(["planning", "building", "ready", "failed"]),
  star_id: z.string().uuid().nullable(),
  plan: StoredFlowPlanSchema,
});

/** The room's live flows, oldest first. One bad row never hides the others. */
export async function listRoomFlowFeed(roomId: string): Promise<StreamFlow[]> {
  if (!z.string().uuid().safeParse(roomId).success) return [];
  try {
    if (isRoomFakeEnabled()) return [];
    const supabase = await createClient(new Headers());
    const { data, error } = await supabase
      .from("design_flows")
      .select("id,name,kind,status,star_id,plan")
      .eq("room_id", roomId)
      .is("deleted_at", null)
      .order("created_at", { ascending: true });
    if (error) return [];
    return (Array.isArray(data) ? data : []).flatMap((item): StreamFlow[] => {
      const row = Row.safeParse(item);
      if (!row.success) return [];
      return [{
        id: row.data.id.toLowerCase(),
        name: row.data.name,
        kind: row.data.kind,
        status: row.data.status,
        starId: row.data.star_id,
        plan: row.data.plan,
      }];
    });
  } catch {
    return [];
  }
}
