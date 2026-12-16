import { createWorkerCompiler } from "@/features/canvas-excalidraw/live/screen-compiler";
import { SavedRow } from "@/features/design/canvas-screen-version";
import { parseLiveFlow, parseLiveScreen } from "./fetch-live-screen";
import { createLiveEngine } from "./native-live-engine";

// This entry point only runs inside the Mac's private compiler web view. Screen
// code is data here. The assembled document runs in a separate, unprivileged view.
declare const MAC_WORKER: string;
type Bridge = { webkit: { messageHandlers: { canvas: { postMessage(input: unknown): Promise<string> } } } };

async function request(input: unknown) {
  const json = await (window as Window & typeof globalThis & Bridge).webkit.messageHandlers.canvas.postMessage(input);
  return JSON.parse(json) as unknown;
}

function startCanvas(roomId: string, runtime: string) {
  const worker = URL.createObjectURL(new Blob([MAC_WORKER], { type: "text/javascript" }));
  let keys: Record<string, string> = {};
  const live = createLiveEngine(roomId, {
    compiler: createWorkerCompiler(() => new Worker(worker)),
    runtimeBundle: async () => runtime,
    readLive: async id => parseLiveScreen(await request({ op: "read", ids: [id] }), id) ?? { status: "error" },
    readFlow: async ids => parseLiveFlow(await request({ op: "flow", ids }), ids) ?? [],
    screenKey: id => keys[id] ?? null,
    saveScreenVersion: async ({ screenId, ...body }) => {
      const reply = SavedRow.safeParse(await request({ op: "save", screenId, body }));
      return reply.success ? reply.data : { status: "error" };
    },
    // Paste creates and names screens through the stream page.
    paste: { create: async () => ({ status: "error" }) },
  });
  Object.assign(window, {
    __orionStream: { live },
    setScreenKeys: (value: Record<string, string>) => { keys = value; },
  });
  return true;
}

Object.assign(window, { startCanvas });
