import { afterEach, describe, expect, it, vi } from "vitest";
import type { ScreenSource } from "@meld/screen-runtime/source";
import { createInlineCompiler } from "@/features/canvas-excalidraw/live/inline-compiler";
import type { ScreenCompiler } from "@/features/canvas-excalidraw/live/screen-compiler";
import type { readBoardConversion, readScreenSource, saveScreenVersion } from "@/features/design/canvas-screen-source";
import { htmlPrototype, reactExample } from "@/features/canvas-excalidraw/paste/paste-fixtures";
import { createLiveEngine, type LiveEngineDeps } from "./native-live-engine";

const ROOM = "6f9619ff-8b86-4011-b42d-00c04fc964ff";
const OTHER = "7f9619ff-8b86-4011-b42d-00c04fc964ff";
const SCREEN = "11111111-1111-4111-8111-111111111111";
const BOARD_ID = `ds-${SCREEN}`;
const VERSION = "22222222-2222-4222-8222-222222222222";
const NEWER = "33333333-3333-4333-8333-333333333333";
const GONE = "This screen isn't open any more.";

const CODE = 'export default function App() { return <main><h1>Welcome</h1></main>; }';
const REACT: ScreenSource = { kind: "react", entry: "App.tsx", files: { "App.tsx": CODE } };
const HEADING = `App.tsx:${CODE.indexOf("<h1>")}:${CODE.indexOf("</h1>") + "</h1>".length}`;
const COMPUTED = 'export default function App() { const title = "Hi"; return <h1>{title}</h1>; }';
const COMPUTED_SRC = `App.tsx:${COMPUTED.indexOf("<h1>")}:${COMPUTED.indexOf("</h1>") + "</h1>".length}`;

type Reply = Record<string, unknown>;

// The real inline compiler does inspect, tweak and links; only compile is faked
// (unless a test asks for the real one) so documents are easy to read.
const real = createInlineCompiler();
const fakeCompiler: ScreenCompiler = {
  ...real,
  compile: async (source) => ({
    ok: true,
    screen: { kind: source.kind, styles: [], scripts: [], html: Object.values(source.files).join(""), links: [] },
  }),
};

function setup(overrides: Partial<LiveEngineDeps> & { source?: ScreenSource; legacy?: boolean } = {}) {
  const { source = REACT, legacy = false, ...rest } = overrides;
  const readSource = vi.fn(async (screenId: string) => ({
    status: "ok" as const,
    screen: legacy
      ? { screenId, versionId: VERSION, formFactor: "mobile" as const, legacy: true as const }
      : { screenId, versionId: VERSION, formFactor: "mobile" as const, legacy: false as const, source, links: [] },
  }));
  const save = vi.fn<typeof saveScreenVersion>(async () => ({ status: "saved", versionId: NEWER }));
  const create = vi.fn(async () => ({ status: "created" as const, screenId: SCREEN, versionId: VERSION }));
  const deps: LiveEngineDeps = {
    readSource: readSource as unknown as typeof readScreenSource,
    saveScreenVersion: save,
    loadLegacy: vi.fn(async () => "<main>Old page</main>"),
    paste: { create },
    compiler: fakeCompiler,
    runtimeBundle: async () => "/* runtime */",
    now: () => 1,
    ...rest,
  };
  return { engine: createLiveEngine(ROOM, deps), deps, readSource, save, create };
}

async function parse(reply: Promise<string>): Promise<Reply> {
  return JSON.parse(await reply) as Reply;
}

async function openScreen(engine: ReturnType<typeof createLiveEngine>, boardScreenId = BOARD_ID) {
  const reply = await parse(engine.open({ roomId: ROOM, boardScreenId }));
  expect(reply.status).toBe("ok");
  return reply.session as string;
}

afterEach(() => {
  vi.useRealTimers();
});

describe("createLiveEngine: open", () => {
  it("opens a versioned React screen with its elements tagged, using the real compiler", async () => {
    const { engine } = setup({ compiler: real });
    const reply = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID }));
    expect(reply).toMatchObject({ status: "ok", kind: "react", entry: "App.tsx", editable: true, files: REACT.files });
    expect(typeof reply.session).toBe("string");
    expect(reply.document).toContain("data-orion-src");
  });

  it("refuses another room without calling anything", async () => {
    const { engine, readSource, deps } = setup();
    const compile = vi.spyOn(deps.compiler, "compile");
    const reply = await parse(engine.open({ roomId: OTHER, boardScreenId: BOARD_ID }));
    expect(reply.status).toBe("error");
    expect(readSource).not.toHaveBeenCalled();
    expect(compile).not.toHaveBeenCalled();
  });

  it("answers bad input with an error instead of throwing", async () => {
    const { engine, readSource } = setup();
    const reply = await parse(engine.open({ roomId: ROOM } as never));
    expect(reply.status).toBe("error");
    expect(readSource).not.toHaveBeenCalled();
  });

  it("opens a screen that can't be read as an error", async () => {
    const { engine, readSource } = setup();
    readSource.mockResolvedValueOnce({ status: "error" } as never);
    expect((await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID }))).status).toBe("error");
  });

  it("opens an older HTML-only screen through loadLegacy and saves it on top of its version", async () => {
    vi.useFakeTimers();
    const { engine, deps, save } = setup({ legacy: true });
    const opened = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID }));
    expect(deps.loadLegacy).toHaveBeenCalledWith(SCREEN, VERSION);
    expect(opened).toMatchObject({ status: "ok", kind: "html", entry: "index.html", editable: true });
    const session = opened.session as string;
    const src = `index.html:0:${"<main>Old page</main>".length}`;
    await engine.tweak({ session, src, tweak: { field: "text", value: "New page" } });
    expect(await parse(engine.close({ session }))).toMatchObject({ status: "saved", versionId: NEWER });
    expect(save).toHaveBeenCalledWith(expect.objectContaining({ screenId: SCREEN, baseVersionId: VERSION, kind: "html", entry: "index.html" }));
  });

  it("opens a board-only screen read-only when nothing is converted behind it", async () => {
    const readConversion = vi.fn(async () => ({ status: "ok" as const, screenId: null }));
    const { engine, readSource } = setup({ readConversion: readConversion as unknown as typeof readBoardConversion });
    const reply = await parse(engine.open({ roomId: ROOM, boardScreenId: "scratch", boardHtml: "<p>Board only</p>" }));
    expect(reply).toMatchObject({ status: "ok", kind: "html", editable: false, files: { "index.html": "<p>Board only</p>" } });
    expect(readSource).not.toHaveBeenCalled();
    const session = reply.session as string;
    const tweak = await parse(engine.tweak({ session, src: "index.html:0:18", tweak: { field: "text", value: "x" } }));
    expect(tweak.status).toBe("error");
  });

  it("opens a board-only screen that was converted as the screen behind it", async () => {
    const readConversion = vi.fn(async () => ({ status: "ok" as const, screenId: SCREEN }));
    const { engine, readSource } = setup({ readConversion: readConversion as unknown as typeof readBoardConversion });
    const reply = await parse(engine.open({ roomId: ROOM, boardScreenId: "scratch", boardHtml: "<p>Board only</p>" }));
    expect(reply).toMatchObject({ status: "ok", kind: "react", editable: true });
    expect(readSource).toHaveBeenCalledWith(SCREEN);
  });

  it("keeps at most 4 sessions and drops the oldest", async () => {
    const { engine } = setup();
    const first = await openScreen(engine);
    for (let index = 0; index < 4; index++) await openScreen(engine);
    expect(await parse(engine.close({ session: first }))).toEqual({ status: "error", message: GONE });
  });
});

describe("createLiveEngine: tweak, inspect and history", () => {
  it("inspects an element, then a text tweak returns the new document and can be undone", async () => {
    const { engine } = setup();
    const session = await openScreen(engine);
    const inspected = await parse(engine.inspect({ session, src: HEADING }));
    expect(inspected).toMatchObject({ status: "ok", fields: { text: { editable: true, value: "Welcome" } } });
    expect(typeof inspected.label).toBe("string");
    expect(inspected.tag).toBe("h1");
    const tweaked = await parse(engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } }));
    expect(tweaked.status).toBe("ok");
    expect(tweaked.document).toContain("Hello");
    expect(tweaked).toMatchObject({ canUndo: true, canRedo: false });
    const edited = CODE.replace("Welcome", '{"Hello"}');
    expect(tweaked.src).toBe(`App.tsx:${edited.indexOf("<h1>")}:${edited.indexOf("</h1>") + "</h1>".length}`);
  });

  it("names the picked element's tag, so the Mac can show image controls for an image", async () => {
    const code = 'export default function App() { return <main><img src="/a.png" alt="" /></main>; }';
    const { engine } = setup({ source: { ...REACT, files: { "App.tsx": code } } });
    const session = await openScreen(engine);
    const start = code.indexOf("<img");
    const src = `App.tsx:${start}:${code.indexOf("/>") + 2}`;
    expect(await parse(engine.inspect({ session, src }))).toMatchObject({ status: "ok", tag: "img" });
    expect(await parse(engine.inspect({ session, src: "Missing.tsx:0:4" }))).toMatchObject({ status: "ok", tag: null });
  });

  it("blocks a tweak on a computed value as not-literal", async () => {
    const { engine } = setup({ source: { ...REACT, files: { "App.tsx": COMPUTED } } });
    const session = await openScreen(engine);
    const reply = await parse(engine.tweak({ session, src: COMPUTED_SRC, tweak: { field: "text", value: "Hello" } }));
    expect(reply).toEqual({ status: "blocked", reason: "not-literal" });
  });

  it("blocks a tweak aimed at an element that isn't there as not-found", async () => {
    const { engine } = setup();
    const session = await openScreen(engine);
    const reply = await parse(engine.tweak({ session, src: "App.tsx:5000:5010", tweak: { field: "text", value: "Hello" } }));
    expect(reply).toEqual({ status: "blocked", reason: "not-found" });
  });

  it("undoes and redoes a tweak", async () => {
    const { engine } = setup();
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    const edited = CODE.replace("Welcome", '{"Hello"}');
    const moved = `App.tsx:${edited.indexOf("<h1>")}:${edited.indexOf("</h1>") + "</h1>".length}`;
    const undone = await parse(engine.history({ session, direction: "undo", src: moved }));
    expect(undone).toMatchObject({ status: "ok", canUndo: false, canRedo: true, src: HEADING });
    expect(undone.document).toContain("Welcome");
    expect(undone.document).not.toContain("Hello");
    const redone = await parse(engine.history({ session, direction: "redo" }));
    expect(redone).toMatchObject({ status: "ok", canUndo: true, canRedo: false });
    expect(redone.document).toContain("Hello");
  });

  it("answers undo with nothing to undo by leaving the screen as it is", async () => {
    const { engine } = setup();
    const session = await openScreen(engine);
    const reply = await parse(engine.history({ session, direction: "undo" }));
    expect(reply).toMatchObject({ status: "ok", canUndo: false, canRedo: false });
    expect(reply.document).toContain("Welcome");
  });

  it("serves the unknown-session message to every session call", async () => {
    const { engine } = setup();
    const missing = "not-a-session";
    const expected = { status: "error", message: GONE };
    expect(await parse(engine.inspect({ session: missing, src: HEADING }))).toEqual(expected);
    expect(await parse(engine.tweak({ session: missing, src: HEADING, tweak: { field: "text", value: "x" } }))).toEqual(expected);
    expect(await parse(engine.history({ session: missing, direction: "undo" }))).toEqual(expected);
    expect(await parse(engine.setCode({ session: missing, files: REACT.files }))).toEqual(expected);
    expect(await parse(engine.close({ session: missing }))).toEqual(expected);
  });
});

describe("createLiveEngine: saving", () => {
  it("never saves on the tweak itself", async () => {
    vi.useFakeTimers();
    const { engine, save } = setup();
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    expect(save).not.toHaveBeenCalled();
  });

  it("saves once, 2 seconds after the last of two tweaks", async () => {
    vi.useFakeTimers();
    const { engine, save } = setup();
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    await vi.advanceTimersByTimeAsync(1_000);
    // The tweak engine writes JSX text as {"…"}, which makes the heading longer; ask for it where it now is.
    const edited = CODE.replace("Welcome", '{"Hello"}');
    const second = `App.tsx:${edited.indexOf("<h1>")}:${edited.indexOf("</h1>") + "</h1>".length}`;
    const tweaked = await parse(engine.tweak({ session, src: second, tweak: { field: "text", value: "Hello there" } }));
    expect(tweaked.status).toBe("ok");
    await vi.advanceTimersByTimeAsync(1_999);
    expect(save).not.toHaveBeenCalled();
    await vi.advanceTimersByTimeAsync(1);
    expect(save).toHaveBeenCalledTimes(1);
    const saved = save.mock.calls[0][0];
    expect(saved).toMatchObject({ screenId: SCREEN, baseVersionId: VERSION });
    expect(saved.files["App.tsx"]).toContain("Hello there");
    expect(saved.files["App.tsx"]).not.toContain("Welcome");
    await vi.advanceTimersByTimeAsync(10_000);
    expect(save).toHaveBeenCalledTimes(1);
  });

  it("builds on the version it saved last", async () => {
    vi.useFakeTimers();
    const { engine, save } = setup();
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    await vi.advanceTimersByTimeAsync(2_000);
    await engine.history({ session, direction: "undo" });
    await vi.advanceTimersByTimeAsync(2_000);
    expect(save).toHaveBeenCalledTimes(2);
    expect(save.mock.calls[1][0]).toMatchObject({ baseVersionId: NEWER, files: REACT.files });
  });

  it("close after a tweak saves once, straight away, and the timer does not save again", async () => {
    vi.useFakeTimers();
    const { engine, save } = setup();
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    expect(await parse(engine.close({ session }))).toEqual({ status: "saved", versionId: NEWER });
    expect(save).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(10_000);
    expect(save).toHaveBeenCalledTimes(1);
    expect(await parse(engine.close({ session }))).toEqual({ status: "error", message: GONE });
  });

  it("settle saves a waiting tweak before the compiler can be released", async () => {
    vi.useFakeTimers();
    const { engine, save } = setup();
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    expect(save).not.toHaveBeenCalled();
    await engine.settle();
    expect(save).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(10_000);
    expect(save).toHaveBeenCalledTimes(1);
  });

  it("close with nothing changed says unchanged and saves nothing", async () => {
    const { engine, save } = setup();
    const session = await openScreen(engine);
    expect(await parse(engine.close({ session }))).toEqual({ status: "unchanged" });
    expect(save).not.toHaveBeenCalled();
  });

  it("close after an undo that returns to the saved text says unchanged", async () => {
    const { engine, save } = setup();
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    await engine.history({ session, direction: "undo" });
    expect(await parse(engine.close({ session }))).toEqual({ status: "unchanged" });
    expect(save).not.toHaveBeenCalled();
  });

  it("close reports a conflict when the screen changed somewhere else", async () => {
    const { engine, save } = setup();
    save.mockResolvedValueOnce({ status: "conflict", versionId: NEWER });
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    expect(await parse(engine.close({ session }))).toEqual({ status: "conflict" });
  });

  it("keeps the edits when a save fails, so close can try again", async () => {
    const { engine, save } = setup();
    save.mockResolvedValueOnce({ status: "error" });
    const session = await openScreen(engine);
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    expect((await parse(engine.close({ session }))).status).toBe("error");
    expect(await parse(engine.close({ session }))).toEqual({ status: "saved", versionId: NEWER });
    expect(save).toHaveBeenCalledTimes(2);
  });
});

describe("createLiveEngine: setCode", () => {
  it("returns compile-error with the problems for broken code, and keeps the screen as it was", async () => {
    const { engine, save } = setup({ compiler: real });
    const session = await openScreen(engine);
    const reply = await parse(engine.setCode({ session, files: { "App.tsx": "export default function App() { return <main> }" } }));
    expect(reply.status).toBe("compile-error");
    expect((reply.errors as string[]).length).toBeGreaterThan(0);
    expect(await parse(engine.close({ session }))).toEqual({ status: "unchanged" });
    expect(save).not.toHaveBeenCalled();
  });

  it("applies working code, can undo it, and saves it", async () => {
    const { engine, save } = setup();
    const session = await openScreen(engine);
    const next = 'export default function App() { return <main>Fresh</main>; }';
    const reply = await parse(engine.setCode({ session, files: { "App.tsx": next } }));
    expect(reply.status).toBe("ok");
    expect(reply.document).toContain("Fresh");
    const undone = await parse(engine.history({ session, direction: "undo" }));
    expect(undone.document).toContain("Welcome");
    await engine.history({ session, direction: "redo" });
    expect(await parse(engine.close({ session }))).toEqual({ status: "saved", versionId: NEWER });
    expect(save).toHaveBeenCalledWith(expect.objectContaining({ files: { "App.tsx": next } }));
  });
});

describe("createLiveEngine: paste", () => {
  it("creates a screen from a pasted React component at the phone size", async () => {
    const { engine, create } = setup();
    const reply = await parse(engine.paste({
      roomId: ROOM, name: "Pasted", code: "export default function App() { return <main>Hi</main>; }", formFactor: "phone",
    }));
    expect(reply).toEqual({ status: "created", boardScreenId: BOARD_ID, width: 390, height: 844 });
    expect(create).toHaveBeenCalledWith(expect.objectContaining({
      roomId: ROOM, name: "Pasted", formFactor: "mobile",
      source: expect.objectContaining({ kind: "react", entry: "App.tsx" }),
    }));
  });

  it("asks for a real name and still succeeds when that ask fails", async () => {
    const nameScreen = vi.fn(async () => { throw new Error("no key"); });
    const { engine } = setup({ nameScreen });
    const reply = await parse(engine.paste({
      roomId: ROOM, name: "Pasted", code: "export default function App() { return <main>Hi</main>; }", formFactor: "phone",
    }));
    expect(reply).toMatchObject({ status: "created", boardScreenId: BOARD_ID });
    expect(nameScreen).toHaveBeenCalledWith(expect.objectContaining({ screenId: SCREEN, placeholder: "Pasted" }));
    await new Promise((resolve) => setTimeout(resolve, 0));
  });

  it("accepts a realistic HTML prototype and a React example through the Mac's paste path", async () => {
    const { engine, create } = setup();
    for (const code of [htmlPrototype(20_000), reactExample(25_000)]) {
      const reply = await parse(engine.paste({ roomId: ROOM, name: "Pasted", code, formFactor: "desktop" }));
      expect(reply).toEqual({ status: "created", boardScreenId: BOARD_ID, width: 1280, height: 832 });
    }
    expect(create).toHaveBeenCalledTimes(2);
    expect(create).toHaveBeenNthCalledWith(1, expect.objectContaining({ source: expect.objectContaining({ kind: "html", entry: "index.html" }) }));
    expect(create).toHaveBeenNthCalledWith(2, expect.objectContaining({ source: expect.objectContaining({ kind: "react", entry: "App.tsx" }) }));
  });

  it("says too large, with the size, only for code that really is over the limit", async () => {
    const { engine, create } = setup();
    for (const code of [`<p>${"x".repeat(300_000)}</p>`, `<p>${"x".repeat(2_000_000)}</p>`]) {
      const reply = await parse(engine.paste({ roomId: ROOM, name: "Big", code, formFactor: "desktop" }));
      expect(reply).toMatchObject({ status: "error", message: expect.stringMatching(/^This code is too large \(\d+ KB\)\. A screen can be at most 256 KB\.$/) });
    }
    expect(create).not.toHaveBeenCalled();
  });

  it("refuses another room, text that isn't code, and a failed save", async () => {
    const { engine, create } = setup();
    expect((await parse(engine.paste({ roomId: OTHER, name: "x", code: "<p>hi</p>", formFactor: "phone" }))).status).toBe("error");
    expect((await parse(engine.paste({ roomId: ROOM, name: "x", code: "just words", formFactor: "tablet" }))).status).toBe("error");
    expect(create).not.toHaveBeenCalled();
    create.mockResolvedValueOnce({ status: "error" } as never);
    expect((await parse(engine.paste({ roomId: ROOM, name: "x", code: "<p>hi</p>", formFactor: "desktop" }))).status).toBe("error");
  });
});
