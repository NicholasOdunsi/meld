import { FlowIds, readLiveFlow } from "@/features/native/live-screen-read";

export const dynamic = "force-dynamic";

export async function GET(request: Request, { params }: { params: Promise<{ roomId: string }> }) {
  const { roomId } = await params;
  const ids = FlowIds.safeParse(new URL(request.url).searchParams.get("screens")?.split(","));
  const headers = new Headers({ "Cache-Control": "private, no-store" });
  if (!ids.success) return Response.json({ records: [] }, { headers, status: 400 });
  const records = await readLiveFlow(roomId, ids.data, headers);
  return Response.json({ records }, { headers });
}
