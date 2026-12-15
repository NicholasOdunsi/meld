import { designScreenIdFromBoardId } from "@/features/canvas-excalidraw/live/live-source";
import { previewChromeCss, previewTheme } from "@/features/canvas-next/preview-theme";
import { LiveFlowSchema, LiveScreenRecordSchema, toLiveRead, type LiveReadResult } from "./live-screen-payload";

function payload(reply: unknown): unknown {
  if (typeof reply !== "string") return reply;
  try {
    return JSON.parse(reply);
  } catch {
    return null;
  }
}

export function parseLiveScreen(reply: unknown, boardScreenId: string): LiveReadResult | undefined {
  const record = LiveScreenRecordSchema.safeParse(payload(reply));
  if (!record.success) return;
  const id = designScreenIdFromBoardId(boardScreenId);
  if (id && record.data.status === "ok" && record.data.screenId !== id) return;
  return toLiveRead(record.data, previewTheme(getComputedStyle(document.body)), previewChromeCss);
}

export function parseLiveFlow(reply: unknown, ids: string[]): LiveReadResult[] | undefined {
  const flow = LiveFlowSchema.safeParse(payload(reply));
  if (!flow.success) return;
  // A warm-up may have finished since the Mac requested the batch.
  const theme = previewTheme(getComputedStyle(document.body));
  const reads: LiveReadResult[] = [];
  for (const id of ids) {
    const screenId = designScreenIdFromBoardId(id);
    const record = flow.data.records.find(row => row.status === "ok" && row.screenId === screenId);
    if (!record) return;
    reads.push(toLiveRead(record, theme, previewChromeCss));
  }
  return reads;
}

export async function fetchLiveScreen(roomId: string, boardScreenId: string): Promise<LiveReadResult> {
  try {
    const response = await read(roomId, `live-screen/${encodeURIComponent(boardScreenId)}`);
    return parseLiveScreen(response, boardScreenId) ?? { status: "error" };
  } catch {
    return { status: "error" };
  }
}

async function read(roomId: string, path: string): Promise<unknown> {
  const response = await fetch(`/api/rooms/${encodeURIComponent(roomId)}/${path}`,
    { credentials: "same-origin", cache: "no-store", headers: { accept: "application/json" } });
  return response.ok ? response.text() : null;
}

export async function fetchLiveFlow(roomId: string, ids: string[]): Promise<LiveReadResult[]> {
  const response = await read(roomId, `live-flow?screens=${ids.map(encodeURIComponent).join(",")}`);
  return parseLiveFlow(response, ids) ?? [];
}
