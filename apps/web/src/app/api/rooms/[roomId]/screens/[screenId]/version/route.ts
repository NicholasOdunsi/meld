import { z } from "zod";
import { ScreenVersionBody, writeScreenVersion } from "@/features/design/canvas-screen-version";
import { createClient } from "@/lib/supabase/server";

const Route = z.object({ roomId: z.string().uuid(), screenId: z.string().uuid() });

// A newer Mac app may be installed before this route is deployed. Signal only
// the server's capability, never whether a room or screen exists.
export function HEAD() {
  return new Response(null, {
    status: 204,
    headers: { "Cache-Control": "no-store", "X-Orion-Screen-Version": "1" },
  });
}

export async function PUT(request: Request, { params }: { params: Promise<z.infer<typeof Route>> }) {
  const headers = new Headers({ "Cache-Control": "private, no-store" });
  const fail = (status: number) => Response.json({ status: "error" }, { status, headers });
  const route = Route.safeParse(await params);
  if (!route.success) return fail(400);
  const { roomId, screenId } = route.data;
  try {
    const client = await createClient(headers);
    const { data, error } = await client.auth.getClaims();
    if (error || !data?.claims?.sub) return fail(401);
    const body = ScreenVersionBody.safeParse(await request.json().catch(() => null));
    if (!body.success) return fail(400);

    // The RPC takes only a screen ID. Also bind it to the room in the URL.
    const screen = await client.from("design_screens").select("id")
      .eq("room_id", roomId).eq("id", screenId).is("deleted_at", null).maybeSingle();
    if (screen.error) return fail(500);
    if (!screen.data) return fail(404);
    const result = await writeScreenVersion(client, screenId, body.data);
    return Response.json(result, { headers });
  } catch {
    return fail(500);
  }
}
