import { z } from "zod";
import { isRoomFakeEnabled } from "@/features/rooms/e2e-gate";
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

type Context = { params: Promise<{ roomId: string }> };

// The Mac Canvas places every built screen and design flow that has no frame on
// the board. Removing a frame there therefore removes the screen or flow too
// (soft delete), and undo brings it back; otherwise it reappears on reopen.
const Ids = z.array(z.string().uuid()).max(200);
const Body = z.object({ screenIds: Ids, flowIds: Ids, deleted: z.boolean() }).strict();

export async function PUT(request: Request, { params }: Context) {
  const { roomId } = await params;
  const headers = new Headers();
  const client = await createClient(headers);
  const { data, error } = await client.auth.getClaims();
  headers.set("Cache-Control", "private, no-store");
  const reply = (body: { status: string }, status = 200) => Response.json(body, { status, headers });
  if (error || !data?.claims?.sub) return reply({ status: "error" }, 401);
  const parsed = Body.safeParse(await request.json().catch(() => null));
  if (!z.string().uuid().safeParse(roomId).success || !parsed.success) return reply({ status: "error" }, 400);
  const { screenIds, flowIds, deleted } = parsed.data;
  if (screenIds.length === 0 && flowIds.length === 0) return reply({ status: "ok" });
  if (isRoomFakeEnabled()) return reply({ status: "ok" });
  const result = await client.rpc("set_canvas_items_deleted", {
    target_room_id: roomId,
    target_screen_ids: screenIds,
    target_flow_ids: flowIds,
    make_deleted: deleted,
  });
  return result.error ? reply({ status: "error" }, 500) : reply({ status: "ok" });
}
