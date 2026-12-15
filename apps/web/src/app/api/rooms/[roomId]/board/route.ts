import { z } from "zod";
import { readRoomExcalidrawBoard, saveRoomExcalidrawBoard } from "@/features/canvas-excalidraw/room-board-actions";
import { BoardSaveBody } from "@/features/native/native-board-handlers";
import { createClient } from "@/lib/supabase/server";

export const dynamic = "force-dynamic";

type Context = { params: Promise<{ roomId: string }> };

async function withRoom({ params }: Context, run: (roomId: string) => Promise<Response>) {
  const { roomId } = await params;
  const headers = new Headers();
  const client = await createClient(headers);
  const { data, error } = await client.auth.getClaims();
  headers.set("Cache-Control", "private, no-store");
  if (error || !data?.claims?.sub) return Response.json({ status: "error" }, { status: 401, headers });
  if (!z.string().uuid().safeParse(roomId).success) {
    return Response.json({ status: "error" }, { status: 400, headers });
  }
  const response = await run(roomId);
  headers.forEach((value, key) => response.headers.set(key, value));
  return response;
}

export async function GET(_request: Request, context: Context) {
  return withRoom(context, async (roomId) => Response.json(await readRoomExcalidrawBoard(roomId)));
}

export async function PUT(request: Request, context: Context) {
  return withRoom(context, async (roomId) => {
    const parsed = BoardSaveBody.safeParse(await request.json().catch(() => null));
    if (!parsed.success) return Response.json({ status: "error" }, { status: 400 });
    const { expectedRevision, document } = parsed.data;
    return Response.json(await saveRoomExcalidrawBoard(roomId, expectedRevision, document.elements, document.screens));
  });
}
