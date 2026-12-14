import { previewChromeCss, previewTheme } from "@/features/canvas-next/preview-theme";
import { LiveScreenRecordSchema, toLiveRead, type LiveReadResult } from "./live-screen-payload";

// The live-open read. One GET, then the legacy document is built here the same
// way `loadLegacy` built it, with this page's theme. Not a server action, so
// several screens can be in flight together.
export async function fetchLiveScreen(roomId: string, boardScreenId: string): Promise<LiveReadResult> {
  try {
    const response = await fetch(
      `/api/rooms/${encodeURIComponent(roomId)}/live-screen/${encodeURIComponent(boardScreenId)}`,
      { credentials: "same-origin", cache: "no-store", headers: { accept: "application/json" } },
    );
    if (!response.ok) return { status: "error" };
    const record = LiveScreenRecordSchema.safeParse(await response.json());
    if (!record.success) return { status: "error" };
    const theme = previewTheme(getComputedStyle(document.body));
    return toLiveRead(record.data, theme, previewChromeCss);
  } catch {
    return { status: "error" };
  }
}
