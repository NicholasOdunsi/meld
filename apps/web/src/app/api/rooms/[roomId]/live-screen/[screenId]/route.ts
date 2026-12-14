import { readLiveScreen } from "@/features/native/live-screen-read";

export const dynamic = "force-dynamic";

// One GET, so the playing screens can read at the same time. Server actions on
// this page run one at a time; this does not.
export async function GET(
  _request: Request,
  { params }: { params: Promise<{ roomId: string; screenId: string }> },
) {
  const { roomId, screenId } = await params;
  const headers = new Headers();
  const record = await readLiveScreen(roomId, screenId, headers);
  const response = Response.json(record, { headers: { "Cache-Control": "private, no-store" } });
  headers.forEach((value, key) => response.headers.append(key, value));
  return response;
}
