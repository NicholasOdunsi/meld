import { previewChromeCss, previewTheme } from "@/features/canvas-next/preview-theme";
import { LiveFlowSchema, LiveScreenRecordSchema, toLiveRead, type LiveReadResult } from "./live-screen-payload";

// The live-open read. One GET, then the legacy document is built here the same
// way `loadLegacy` built it, with this page's theme. Not a server action, so
// several screens can be in flight together.
export async function fetchLiveScreen(roomId: string, boardScreenId: string): Promise<LiveReadResult> {
  try {
    const response = await read(roomId, `live-screen/${encodeURIComponent(boardScreenId)}`);
    const record = LiveScreenRecordSchema.safeParse(response);
    if (!record.success) return { status: "error" };
    const theme = previewTheme(getComputedStyle(document.body));
    return toLiveRead(record.data, theme, previewChromeCss);
  } catch {
    return { status: "error" };
  }
}

async function read(roomId: string, path: string): Promise<unknown> {
  const response = await fetch(`/api/rooms/${encodeURIComponent(roomId)}/${path}`,
    { credentials: "same-origin", cache: "no-store", headers: { accept: "application/json" } });
  return response.ok ? response.json() : null;
}

export async function fetchLiveFlow(roomId: string, ids: string[]): Promise<LiveReadResult[]> {
  const { records } = LiveFlowSchema.parse(await read(roomId, `live-flow?screens=${ids.map(encodeURIComponent).join(",")}`));
  const theme = previewTheme(getComputedStyle(document.body));
  return records.map(record => toLiveRead(record, theme, previewChromeCss));
}
