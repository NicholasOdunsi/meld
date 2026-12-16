import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { ScreenSource } from "@meld/screen-runtime/source";
import { createInlineCompiler } from "@/features/canvas-excalidraw/live/inline-compiler";
import type { ScreenCompiler } from "@/features/canvas-excalidraw/live/screen-compiler";
import type { saveScreenVersion } from "@/features/design/canvas-screen-source";
import { htmlPrototype, reactExample } from "@/features/canvas-excalidraw/paste/paste-fixtures";
import { fetchLiveFlow, fetchLiveScreen } from "./fetch-live-screen";
import { LiveScreenRecordSchema, toLiveRead, type LiveReadResult } from "./live-screen-payload";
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

const LEGACY_HTML = "<main>Old page</main>";

function material(source: ScreenSource = REACT, legacy = false): LiveReadResult {
  return {
    status: "ok",
    versionId: VERSION,
    screenId: SCREEN,
    legacy,
    source: legacy ? { kind: "html", entry: "index.html", files: { "index.html": LEGACY_HTML } } : source,
  };
}

function setup(overrides: Partial<LiveEngineDeps> & { source?: ScreenSource; legacy?: boolean } = {}) {
  const { source = REACT, legacy = false, ...rest } = overrides;
  const readLive = vi.fn(async (_boardScreenId: string) => material(source, legacy));
  const save = vi.fn<typeof saveScreenVersion>(async () => ({ status: "saved", versionId: NEWER }));
  const create = vi.fn(async () => ({ status: "created" as const, screenId: SCREEN, versionId: VERSION }));
  const deps: LiveEngineDeps = {
    readLive,
    readFlow: ids => Promise.all(ids.map(id => readLive(id))),
    screenKey: id => id === SCREEN ? "welcome" : "signup",
    saveScreenVersion: save,
    paste: { create },
    compiler: fakeCompiler,
    runtimeBundle: async () => "/* runtime */",
    ...rest,
  };
  return { engine: createLiveEngine(ROOM, deps), deps, readLive, save, create };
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
  vi.restoreAllMocks();
});

describe("Mac screen reads", () => {
  const legacy = {
    status: "ok", versionId: VERSION, screenId: SCREEN, legacy: true, name: "Name your picnic",
    formFactor: "mobile", layout: null,
    preview: { markup: "<main>Picnic</main>", styles: "main{}", script: null, actions: [] },
  };
  const batch = { records: [legacy, { ...material(), screenId: OTHER, versionId: NEWER }] };
  const screens = [{ boardScreenId: BOARD_ID, versionId: VERSION }, { boardScreenId: `ds-${OTHER}`, versionId: NEWER }];

  function withFetch(response: unknown) {
    vi.stubGlobal("document", { body: {} });
    vi.stubGlobal("getComputedStyle", () => ({ getPropertyValue: () => "CanvasText" }));
    const fetch = vi.fn(async () => Response.json(response));
    vi.stubGlobal("fetch", fetch);
    const { engine } = setup({
      readLive: id => fetchLiveScreen(ROOM, id),
      readFlow: ids => fetchLiveFlow(ROOM, ids),
    });
    return { engine, fetch };
  }

  afterEach(() => vi.unstubAllGlobals());

  it.each([
    [JSON.stringify(legacy), 0],
    [undefined, 1],
    ["{", 1],
    [{ ...legacy, preview: {} }, 1],
    [{ ...legacy, screenId: OTHER }, 1],
  ] as const)("opens a legacy record with the page theme, fetching only on a miss (#%#)", async (preRead, requests) => {
    const { engine, fetch } = withFetch(legacy);
    expect(engine.needsRead(BOARD_ID, VERSION)).toBe(true);
    const reply = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID, preRead }));
    expect(reply.document).toContain("Picnic");
    expect(reply.document).toContain("--color-text-primary: CanvasText");
    expect(fetch).toHaveBeenCalledTimes(requests);
    expect(engine.needsRead(BOARD_ID, VERSION)).toBe(false);
    expect(engine.needsRead(BOARD_ID, NEWER)).toBe(true);
  });

  it.each([
    [JSON.stringify(batch), 0],
    [undefined, 1],
    [{ records: [legacy, {}] }, 1],
    [{ records: [legacy] }, 1],
  ] as const)("opens the flow and falls back to one GET for a missing or invalid batch (#%#)", async (preRead, requests) => {
    const { engine, fetch } = withFetch(batch);
    const reply = await parse(engine.openFlow({ roomId: ROOM, runtime: "external", screens, preRead }));
    expect(reply.screens).toMatchObject(screens);
    expect(reply.host).toContain("Picnic");
    expect(reply.host).toContain("Welcome");
    expect(fetch).toHaveBeenCalledTimes(requests);
  });

  it("combines a cached document and a Mac batch containing just the missing member", async () => {
    const { engine, fetch } = withFetch(null);
    const { hash } = JSON.parse(await engine.runtime());
    const cached = { source: REACT, runtimeHash: hash, document: "<main>Saved</main>" };
    const reply = await parse(engine.openFlow({
      roomId: ROOM, runtime: "external", screens: [{ ...screens[0], cached }, screens[1]],
      preRead: { records: [batch.records[1]] },
    }));
    expect(reply.screens).toMatchObject(screens);
    expect(reply.host).toContain("Saved");
    expect(reply.host).toContain("Welcome");
    expect(fetch).not.toHaveBeenCalled();
  });

  it("uses the matching flow record when a warm-up completes during the Mac read", async () => {
    const { engine, fetch } = withFetch(null);
    await engine.open({ roomId: ROOM, boardScreenId: BOARD_ID, preRead: legacy });
    const reply = await parse(engine.openFlow({ roomId: ROOM, runtime: "external", screens, preRead: batch }));
    expect(reply.screens).toMatchObject(screens);
    expect(fetch).not.toHaveBeenCalled();
  });
});

describe("createLiveEngine: open", () => {
  it("shares the bundle across opens and sends a document only for a missing or stale version", async () => {
    const js = readFileSync("public/screen-runtime/runtime.js", "utf8");
    const hash = createHash("sha256").update(js).digest("hex");
    const record = LiveScreenRecordSchema.parse(material());
    const { engine } = setup({
      compiler: real, runtimeBundle: async () => js, readLive: async () => toLiveRead(record, ""),
    });
    const input = { roomId: ROOM, boardScreenId: BOARD_ID, versionId: VERSION };
    const external = { ...input, runtime: "external" as const };
    const [bundle, again] = await Promise.all([engine.runtime(), engine.runtime()]);
    expect(JSON.parse(bundle)).toEqual({ status: "ok", js, hash });
    expect(again).toEqual(bundle);

    const [full, inline] = await Promise.all([parse(engine.open(external)), parse(engine.open(input))]);
    const fields = { status: "ok", versionId: VERSION, runtimeHash: hash, ...REACT, editable: true };
    expect(full).toMatchObject(fields);
    expect(full.document).toContain(`<script src="orion-runtime://bundle/${hash}.js"></script>`);
    expect(full.document).toContain("script-src 'unsafe-inline' orion-runtime:;");
    expect(full.document).not.toContain(js.slice(0, 200));
    expect(inline.document).not.toContain("orion-runtime:");
    expect(inline.document).toContain(js.slice(0, 200));

    const hit = await parse(engine.open({ ...external, documentless: true }));
    expect(hit).toEqual({ ...fields, session: expect.any(String) });
    expect(hit.session).not.toBe(full.session);
    const stale = await parse(engine.open({ ...external, versionId: NEWER, documentless: true }));
    expect(stale.document).toBe(full.document);
    expect(stale.versionId).toBe(VERSION);
    const sessionOnly = await parse(engine.open({ ...input, documentless: true }));
    expect(sessionOnly).toEqual({ status: "ok", session: expect.any(String), ...REACT, editable: true, versionId: VERSION });
  });

  it("keeps the external document for unversioned board HTML", async () => {
    const { engine } = setup({ compiler: real, readLive: async () => ({ status: "absent" }) });
    const boardHtml = "<main>Board only</main>";
    const reply = await parse(engine.open({
      roomId: ROOM, boardScreenId: "scratch", boardHtml, runtime: "external", documentless: true,
    }));
    expect(reply).toEqual({
      status: "ok", session: expect.any(String), kind: "html", entry: "index.html", editable: false,
      files: { "index.html": boardHtml }, runtimeHash: expect.stringMatching(/^[a-f0-9]{64}$/),
      document: expect.stringContaining("orion-runtime://bundle/"),
    });
  });

  it("opens a versioned React screen with its elements tagged, using the real compiler", async () => {
    const { engine } = setup({ compiler: real });
    const reply = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID }));
    expect(reply).toMatchObject({ status: "ok", kind: "react", entry: "App.tsx", editable: true, files: REACT.files });
    expect(typeof reply.session).toBe("string");
    expect(reply.document).toContain("data-orion-src");
  });

  it("refuses another room without calling anything", async () => {
    const { engine, readLive, deps } = setup();
    const compile = vi.spyOn(deps.compiler, "compile");
    const reply = await parse(engine.open({ roomId: OTHER, boardScreenId: BOARD_ID }));
    expect(reply.status).toBe("error");
    expect(readLive).not.toHaveBeenCalled();
    expect(compile).not.toHaveBeenCalled();
  });

  it("answers bad input with an error instead of throwing", async () => {
    const { engine, readLive } = setup();
    const reply = await parse(engine.open({ roomId: ROOM } as never));
    expect(reply.status).toBe("error");
    expect(readLive).not.toHaveBeenCalled();
  });

  it("opens a screen that can't be read as an error", async () => {
    const { engine, readLive } = setup();
    readLive.mockResolvedValueOnce({ status: "error" });
    expect((await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID }))).status).toBe("error");
    expect(readLive).toHaveBeenCalledTimes(1);
  });

  it("opens an older HTML-only screen from the single read and saves it on top of its version", async () => {
    vi.useFakeTimers();
    const { engine, readLive, save } = setup({ legacy: true });
    const opened = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID }));
    expect(readLive).toHaveBeenCalledTimes(1);
    expect(readLive).toHaveBeenCalledWith(BOARD_ID);
    expect(opened).toMatchObject({ status: "ok", kind: "html", entry: "index.html", editable: true });
    const session = opened.session as string;
    const src = `index.html:0:${LEGACY_HTML.length}`;
    await engine.tweak({ session, src, tweak: { field: "text", value: "New page" } });
    expect(await parse(engine.close({ session }))).toMatchObject({ status: "saved", versionId: NEWER });
    expect(save).toHaveBeenCalledWith(expect.objectContaining({ screenId: SCREEN, baseVersionId: VERSION, kind: "html", entry: "index.html" }));
  });

  it("opens a board-only screen read-only when the read says nothing is behind it", async () => {
    const { engine, readLive } = setup();
    readLive.mockResolvedValue({ status: "absent" });
    const reply = await parse(engine.open({ roomId: ROOM, boardScreenId: "scratch", boardHtml: "<p>Board only</p>" }));
    expect(reply).toMatchObject({ status: "ok", kind: "html", editable: false, files: { "index.html": "<p>Board only</p>" } });
    expect(readLive).toHaveBeenCalledTimes(1);
    const session = reply.session as string;
    const tweak = await parse(engine.tweak({ session, src: "index.html:0:18", tweak: { field: "text", value: "x" } }));
    expect(tweak.status).toBe("error");
  });

  it("opens a board-only screen that was converted as the screen behind it", async () => {
    const { engine, readLive } = setup();
    const reply = await parse(engine.open({ roomId: ROOM, boardScreenId: "scratch", boardHtml: "<p>Board only</p>" }));
    expect(reply).toMatchObject({ status: "ok", kind: "react", editable: true });
    expect(readLive).toHaveBeenCalledTimes(1);
    expect(readLive).toHaveBeenCalledWith("scratch");
  });

  it("keeps at most 4 sessions and drops the oldest", async () => {
    const { engine } = setup();
    const first = await openScreen(engine);
    for (let index = 0; index < 4; index++) await openScreen(engine);
    expect(await parse(engine.close({ session: first }))).toEqual({ status: "error", message: GONE });
  });

  it("serves a cached version with no read and no compile, and a new session each time", async () => {
    const { engine, readLive, deps } = setup();
    const compile = vi.spyOn(deps.compiler, "compile");
    const first = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID, versionId: VERSION }));
    const second = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID, versionId: VERSION }));
    expect(first.status).toBe("ok");
    expect(second.session).not.toBe(first.session);
    expect(second.document).toBe(first.document);
    expect(readLive).toHaveBeenCalledTimes(1);
    expect(compile).toHaveBeenCalledTimes(1);
  });

  it("reads and compiles when the version is not cached", async () => {
    const { engine, readLive, deps } = setup();
    const compile = vi.spyOn(deps.compiler, "compile");
    const other = "44444444-4444-4444-8444-444444444444";
    readLive.mockResolvedValueOnce({ status: "ok", versionId: other, screenId: SCREEN, legacy: false, source: REACT });
    const opened = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID, versionId: other }));
    expect(opened.status).toBe("ok");
    expect(readLive).toHaveBeenCalledTimes(1);
    expect(compile).toHaveBeenCalledTimes(1);
  });

  it("drops a version from the cache when it is saved, and serves the saved document instead", async () => {
    const { engine, readLive, deps } = setup();
    const compile = vi.spyOn(deps.compiler, "compile");
    const opened = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID, versionId: VERSION }));
    const session = opened.session as string;
    await engine.tweak({ session, src: HEADING, tweak: { field: "text", value: "Hello" } });
    expect(await parse(engine.close({ session }))).toMatchObject({ status: "saved", versionId: NEWER });
    readLive.mockClear();
    compile.mockClear();
    const again = await parse(engine.open({ roomId: ROOM, boardScreenId: BOARD_ID, versionId: VERSION }));
    expect(readLive).not.toHaveBeenCalled();
    expect(compile).not.toHaveBeenCalled();
    expect(again.document).toContain("Hello");
    expect(again.document).not.toContain("Welcome");
    expect(again.session).not.toBe(session);
  });

  it("starts a tapped screen before warm-ups that are still waiting", async () => {
    const first = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
    const second = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
    const third = "cccccccc-cccc-4ccc-8ccc-cccccccccccc";
    const ids = [`ds-${first}`, `ds-${second}`, `ds-${third}`];
    let release: () => void = () => undefined;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    const started: string[] = [];
    const { engine } = setup({
      readLive: vi.fn(async (boardScreenId: string) => {
        started.push(boardScreenId);
        if (boardScreenId === ids[0]) await gate;
        return { status: "ok" as const, versionId: VERSION, screenId: first, legacy: false, source: REACT };
      }),
    });
    const warming = engine.warm({
      roomId: ROOM,
      screens: ids.map((boardScreenId) => ({ boardScreenId })),
    });
    expect(started).toEqual([ids[0]]);
    expect(engine.needsRead(ids[2])).toBe(false);
    const opening = engine.open({ roomId: ROOM, boardScreenId: ids[2], priority: "now" });
    expect(started).toEqual([ids[0], ids[2]]);
    release();
    expect((await parse(opening)).status).toBe("ok");
    await warming;
    expect(started).toEqual([ids[0], ids[2], ids[1]]);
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

describe("live.openFlow", () => {
  it("assembles real legacy and React screens, and only reads missing versions", async () => {
    const records = [
      { status: "ok", screenId: SCREEN, versionId: VERSION, legacy: true, name: "Name your picnic",
        formFactor: "mobile", layout: null, preview: {
          markup: '<main><input placeholder="Name"><button data-meld-action="continue">Continue</button></main>',
          styles: "main{display:block}", script: null,
          actions: [{ id: "continue", label: "Continue", targetScreenKey: "signup", targetScreenId: OTHER }],
        } },
      { ...material(), screenId: OTHER, versionId: NEWER, source: { ...REACT,
        files: { "App.tsx": 'export default () => <button data-goto="finish">Next</button>' } } },
      { ...material(), screenId: ROOM, versionId: SCREEN },
    ].map(row => toLiveRead(LiveScreenRecordSchema.parse(row), ""));
    const screens = [SCREEN, OTHER, ROOM].map((id, i) => ({ boardScreenId: `ds-${id}`, versionId: [VERSION, NEWER, SCREEN][i] }));
    const readFlow = vi.fn(async (ids: string[]) => ids.map(id => records[screens.findIndex(row => row.boardScreenId === id)]));
    const { engine, readLive } = setup({
      compiler: real, runtimeBundle: async () => readFileSync("public/screen-runtime/runtime.js", "utf8"),
      readFlow, screenKey: id => id === SCREEN ? "welcome" : id === OTHER ? "signup" : "finish",
    });
    const input = { roomId: ROOM, screens, runtime: "external" as const };
    const raw = await engine.openFlow(input);
    const flow = JSON.parse(raw);
    expect(flow.status).toBe("ok");
    expect(flow.host).toContain("frame.srcdoc");
    expect(flow.screens).toMatchObject(screens);
    expect(readFlow).toHaveBeenCalledWith(screens.map(row => row.boardScreenId));
    const again = JSON.parse(await engine.openFlow(input));
    expect(again.host).toBe(flow.host);
    expect(again.screens[0].session).not.toBe(flow.screens[0].session);
    expect(readFlow).toHaveBeenCalledTimes(1);
    expect(readLive).not.toHaveBeenCalled();

    const disk = flow.screens[2];
    const cold = setup({ readFlow, compiler: real, runtimeBundle: async () => readFileSync("public/screen-runtime/runtime.js", "utf8") });
    const cached = { source: REACT, runtimeHash: disk.runtimeHash, document: disk.document };
    const warm = JSON.parse(await cold.engine.openFlow({ ...input, screens: [screens[0], { ...screens[2], cached }] }));
    expect(readFlow).toHaveBeenLastCalledWith([BOARD_ID]);
    expect(warm.screens[1].document).toBeUndefined();
    expect(warm.host).toContain("Welcome");
  });

  it("keeps all twelve sessions editable and rejects a thirteenth member", async () => {
    const screens = Array.from({ length: 12 }, (_, i) => ({ boardScreenId: `ds-${SCREEN.slice(0, -2)}${String(i).padStart(2, "0")}` }));
    const { engine } = setup({ readFlow: async ids => ids.map(id => ({
      status: "ok", legacy: false, screenId: id.slice(3), versionId: id.slice(3), source: REACT,
    })) });
    const input = { roomId: ROOM, screens, runtime: "external" as const };
    const flow = JSON.parse(await engine.openFlow(input));
    expect(flow.screens).toHaveLength(12);
    expect(await parse(engine.inspect({ session: flow.screens[0].session, src: HEADING }))).toMatchObject({ status: "ok" });
    expect(await parse(engine.openFlow({ ...input, screens: [...screens, { boardScreenId: BOARD_ID }] }))).toMatchObject({ status: "error" });
  });
});
