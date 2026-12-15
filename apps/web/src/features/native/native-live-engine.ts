import { z } from "zod";
import { frameSizeForFormFactor, type FormFactor } from "@meld/prototype";
import type { CompiledScreen } from "@meld/screen-runtime";
import { assembleScreenDocument } from "@meld/screen-runtime/document";
import { FIELDS, MAX_TEXT_RUNS } from "@meld/screen-runtime/edit/types";
import { MAX_SCREEN_SOURCE_BYTES, ScreenFilesSchema, ScreenSourceSchema, type ScreenSource } from "@meld/screen-runtime/source";
import { MAX_SCREEN_HTML_CHARS } from "@/features/canvas-excalidraw/board-persistence";
import { FRAME_CSP } from "@/features/canvas-excalidraw/frame-document";
import { parseElementTag, remapTag } from "@/features/canvas-excalidraw/live/element-tag";
import { shiftTag } from "@/features/canvas-excalidraw/live/element-session";
import { designScreenIdFromBoardId } from "@/features/canvas-excalidraw/live/live-source";
import type { ScreenCompiler } from "@/features/canvas-excalidraw/live/screen-compiler";
import { createPastedScreen, type PasteDeps } from "@/features/canvas-excalidraw/paste/create-pasted-screen";
import { detectScreenKind } from "@/features/canvas-excalidraw/paste/detect-kind";
import { buildPastedSource, tooLargeMessage } from "@/features/canvas-excalidraw/paste/paste-source";
import type { saveScreenVersion } from "@/features/design/canvas-screen-source";
import { parseLiveFlow, parseLiveScreen } from "./fetch-live-screen";
import { flowHost } from "./live-flow-host";
import { createOpenQueue, type OpenPriority } from "./live-open-queue";
import type { LiveReadResult } from "./live-screen-payload";
import {
  createSession, describeIssue, elementLabel, elementTagName, historyFlags, historyTarget, recordChange, sameFiles, stepHistory,
  type Files, type LiveSession,
} from "./native-live-session";

// The page's half of a live screen on the Mac board. Swift opens a screen here,
// shows the compiled document in its own web view, and sends tweaks and code
// edits back. The compiling, editing and saving all reuse what the web Canvas
// already does. Every answer is a JSON string, like the board handlers.
export type LiveEngineHandlers = {
  runtime(): Promise<string>;
  needsRead(boardScreenId: string, versionId?: string): boolean;
  openFlow(input: z.infer<typeof Schemas.openFlow>): Promise<string>;
  // boardScreenId is the id in the board link, e.g. "ds-<uuid>" or a board-only id.
  // `versionId` lets a screen already compiled at that version open from the cache. `priority` defaults to "now".
  open(input: z.infer<typeof Schemas.open>): Promise<string>;
  //  → { status: "ok", session: string, document?: string, versionId?: string, runtimeHash?: string, kind: "html" | "react", files: Record<string,string>, entry: string, editable: boolean }
  //  | { status: "error", message: string }
  inspect(input: { session: string; src: string }): Promise<string>;
  //  → { status: "ok", fields: Record<Field, FieldState> | null, label: string, tag: string | null }
  //    tag is the name the element is written with ("img", "div", "Card"), so the Mac shows the right controls.
  tweak(input: { session: string; src: string; tweak: { field: Field; value: string; index?: number } }): Promise<string>;
  //  → { status: "ok", document: string, canUndo: boolean, canRedo: boolean } | { status: "blocked", reason: "not-found" | "not-literal" }
  history(input: { session: string; direction: "undo" | "redo"; src?: string }): Promise<string>;
  //  → { status: "ok", document: string, canUndo: boolean, canRedo: boolean } | { status: "error", message: string }
  setCode(input: { session: string; files: Record<string, string> }): Promise<string>;
  //  → { status: "ok", document: string } | { status: "compile-error", errors: string[] }
  close(input: { session: string }): Promise<string>;
  //  → { status: "saved", versionId: string } | { status: "unchanged" } | { status: "conflict" } | { status: "error", message: string }
  // Reads and compiles every screen, at a lower priority than open. Fills the version cache only.
  warm(input: { roomId: string; screens: { boardScreenId: string; versionId?: string }[] }): Promise<string>;
  //  → { status: "ok" }
  // A tap on a screen that is still waiting behind warm-ups. It runs next.
  boost(input: { boardScreenId: string }): Promise<string>;
  //  → { status: "ok" }
  paste(input: { roomId: string; name: string; code: string; formFactor: "phone" | "tablet" | "desktop" }): Promise<string>;
  //  → { status: "created", boardScreenId: string, width: number, height: number } | { status: "error", message: string }
};
type Field = (typeof FIELDS)[number];

export type LiveEngineDeps = {
  // One read for everything open needs: the source, or the legacy document, and its version id.
  readLive: (boardScreenId: string) => Promise<LiveReadResult>;
  readFlow: (ids: string[]) => Promise<LiveReadResult[]>;
  screenKey: (screenId: string) => string | null;
  saveScreenVersion: typeof saveScreenVersion;
  paste: Pick<PasteDeps, "create">;
  // Best-effort name, as the web paste dialog does. Absent in tests.
  nameScreen?: (input: { screenId: string; placeholder: string; source: ScreenSource }) => Promise<unknown>;
  compiler: ScreenCompiler;
  // The vendored runtime shared by live documents.
  runtimeBundle: () => Promise<string>;
};

const MAX_OPEN_GROUPS = 4;
const SAVE_DELAY_MS = 2000;
const GONE = "This screen isn't open any more.";
const LOAD_FAILED = "This screen could not be loaded.";
const READ_ONLY = "This screen can't be edited.";
const NOT_SAVED = "Not saved yet.";
const PASTE_FAILED = "Couldn't create that screen. Try again.";
const SOMETHING_WRONG = "Something went wrong. Try again.";
const NO_COMPILE_REASON = "This code could not be compiled.";

const FORM_FACTORS: Record<"phone" | "tablet" | "desktop", FormFactor> = { phone: "mobile", tablet: "tablet", desktop: "desktop" };
const BoardId = z.string().regex(/^[a-z][a-z0-9_-]{0,63}$/);
const Session = z.string().min(1).max(100);
const Schemas = {
  openFlow: z.object({
    roomId: z.string().uuid(),
    preRead: z.unknown().optional(),
    runtime: z.literal("external"),
    screens: z.array(z.object({
      boardScreenId: BoardId,
      versionId: z.string().uuid().optional(),
      cached: z.object({ runtimeHash: z.string(), source: ScreenSourceSchema, document: z.string().min(1) }).strict().optional(),
    }).strict()).min(1).max(12),
  }).strict(),
  open: z.object({
    roomId: z.string().uuid(),
    boardScreenId: BoardId,
    boardHtml: z.string().max(MAX_SCREEN_HTML_CHARS).optional(),
    versionId: z.string().uuid().optional(),
    preRead: z.unknown().optional(),
    runtime: z.literal("external").optional(),
    documentless: z.boolean().optional(),
    priority: z.enum(["now", "warm"]).optional(),
  }).strict(),
  inspect: z.object({ session: Session, src: z.string().min(1).max(200) }).strict(),
  tweak: z.object({
    session: Session,
    src: z.string().min(1).max(200),
    tweak: z.object({
      field: z.enum(FIELDS),
      value: z.string().max(MAX_SCREEN_SOURCE_BYTES),
      index: z.number().int().min(0).max(MAX_TEXT_RUNS - 1).optional(),
    }).strict(),
  }).strict(),
  history: z.object({ session: Session, direction: z.enum(["undo", "redo"]), src: z.string().min(1).max(200).optional() }).strict(),
  setCode: z.object({ session: Session, files: ScreenFilesSchema }).strict(),
  close: z.object({ session: Session }).strict(),
  boost: z.object({ boardScreenId: BoardId }).strict(),
  warm: z.object({
    roomId: z.string().uuid(),
    screens: z.array(z.object({
      boardScreenId: BoardId,
      versionId: z.string().uuid().optional(),
    }).strict()).max(24),
  }).strict(),
  paste: z.object({
    roomId: z.string().uuid(),
    name: z.string().trim().min(1).max(120),
    code: z.string(),
    formFactor: z.enum(["phone", "tablet", "desktop"]),
  }).strict(),
};

// A failure whose message is fit to show; anything else becomes SOMETHING_WRONG.
class LiveFailure extends Error {}
const failure = (message: string) => ({ status: "error" as const, message });

type Rendered = { ok: true; document: string } | { ok: false; errors: string[] };
type SaveOutcome =
  | { status: "saved"; versionId: string } | { status: "unchanged" } | { status: "conflict" } | { status: "error"; message: string };

export type LiveEngine = LiveEngineHandlers & {
  // Saves anything still waiting. The page awaits this before it lets the compiler go.
  settle(): Promise<void>;
};

const EXTERNAL_CSP = FRAME_CSP.replace("script-src 'unsafe-inline'", "script-src 'unsafe-inline' orion-runtime:");
type Runtime = { js: string; hash: string };

export function createLiveEngine(roomId: string, deps: LiveEngineDeps): LiveEngine {
  const sessions = new Map<string, LiveSession>();

  // The runtime and its sha256, worked out once. A failed load is tried again next time.
  let runtimeOnce: Promise<Runtime> | undefined;
  function sharedRuntime(): Promise<Runtime> {
    runtimeOnce ??= deps.runtimeBundle().then(async (js) => {
      const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(js));
      return { js, hash: Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("") };
    }).catch((error: unknown) => {
      runtimeOnce = undefined;
      throw error;
    });
    return runtimeOnce;
  }

  // Validates the input, then answers with JSON. Nothing escapes as an exception.
  function handler<S extends z.ZodType>(schema: S, run: (input: z.infer<S>) => Promise<unknown>) {
    return async (input?: unknown): Promise<string> => {
      const parsed = schema.safeParse(input);
      if (!parsed.success) return JSON.stringify(failure(SOMETHING_WRONG));
      try {
        return JSON.stringify(await run(parsed.data));
      } catch (error) {
        return JSON.stringify(failure(error instanceof LiveFailure ? error.message : SOMETHING_WRONG));
      }
    };
  }

  // Compiler trouble (the worker stopped, say) is worth showing as it is worded.
  async function compilerCall<T>(work: () => Promise<T>): Promise<T> {
    try {
      return await work();
    } catch (error) {
      throw new LiveFailure(error instanceof Error && error.message ? error.message : SOMETHING_WRONG);
    }
  }

  // Live mode: elements are tagged, so a click in the frame says which source element it is.
  const compile = (source: ScreenSource) => compilerCall(async () => {
    const result = await deps.compiler.compile(source, { tagElements: true });
    if (result.ok) return result;
    return { ok: false as const, errors: result.errors.length ? result.errors.map(describeIssue) : [NO_COMPILE_REASON] };
  });

  async function assemble(screen: CompiledScreen, runtime?: Runtime) {
    return assembleScreenDocument(screen, {
      csp: runtime ? EXTERNAL_CSP : FRAME_CSP,
      runtimeBundle: runtime?.js ?? await deps.runtimeBundle(),
      runtimeSrc: runtime ? `orion-runtime://bundle/${runtime.hash}.js` : undefined,
    });
  }

  async function render(source: ScreenSource, runtime?: Runtime): Promise<Rendered> {
    const result = await compile(source);
    if (!result.ok) return result;
    return { ok: true, document: await assemble(result.screen, runtime) };
  }

  // The queue shares compilation. Only the final document depends on the runtime form.
  type Prepared = { versionId: string; screenId: string; source: ScreenSource; screen?: CompiledScreen };
  const compiled = new Map<string, Prepared>();
  const byVersion = new Map<string, string>();
  const currentByScreen = new Map<string, string>();
  const boardToScreen = new Map<string, string>();
  const replaced = new Set<string>();
  const queue = createOpenQueue();

  function cached(boardScreenId: string, versionHint?: string): Prepared | undefined {
    if (!versionHint) return undefined;
    const exact = compiled.get(versionHint);
    if (exact) return exact;
    if (!replaced.has(versionHint)) return undefined;
    const screenId = designScreenIdFromBoardId(boardScreenId) ?? boardToScreen.get(boardScreenId);
    const current = screenId ? currentByScreen.get(screenId) : undefined;
    return current ? compiled.get(current) : undefined;
  }

  function needsRead(id: string, version?: string): boolean {
    return !cached(id, version) && !queue.has(id);
  }

  function remember(boardScreenId: string, prepared: Prepared): void {
    compiled.set(prepared.versionId, prepared);
    currentByScreen.set(prepared.screenId, prepared.versionId);
    boardToScreen.set(boardScreenId, prepared.screenId);
  }

  function forget(version: string) {
    compiled.delete(version);
    byVersion.delete(version);
    byVersion.delete(version + "|ext");
    replaced.add(version);
  }

  // The saved version replaces the one this session opened. The old document must not be served again.
  function rememberSaved(session: LiveSession, versionId: string): void {
    const previous = session.base;
    if (previous && previous !== versionId) {
      forget(previous);
    }
    if (!session.screenId) return;
    remember(session.screenId, {
      versionId,
      screenId: session.screenId,
      source: { kind: session.kind, entry: session.entry, files: { ...session.files } },
    });
    byVersion.set(versionId, session.document);
  }

  async function documentFor(prepared: Prepared, runtime?: Runtime) {
    const key = prepared.versionId + (runtime ? "|ext" : "");
    const hit = byVersion.get(key);
    if (hit !== undefined) return hit;
    const screen = prepared.screen ?? await compileForOpen(prepared.source);
    const document = await assemble(screen, runtime);
    if (compiled.get(prepared.versionId) === prepared) byVersion.set(key, document);
    return document;
  }

  async function compileForOpen(source: ScreenSource) {
    const result = await compile(source);
    if (!result.ok) throw new LiveFailure(result.errors[0]);
    return result.screen;
  }

  function opened(prepared: Prepared, document: string, documentless: boolean, runtime?: Runtime, group?: string) {
    const { source } = prepared;
    const session = createSession({
      id: crypto.randomUUID(), group, kind: source.kind, entry: source.entry,
      screenId: prepared.screenId, base: prepared.versionId, files: source.files, document,
    });
    admit(session);
    return {
      status: "ok" as const, session: session.id, document: documentless ? undefined : document, kind: source.kind,
      runtimeHash: runtime?.hash, versionId: runtime || documentless ? prepared.versionId : undefined,
      files: source.files, entry: source.entry, editable: true,
    };
  }

  async function load(
    boardScreenId: string, versionHint: string | undefined, priority: OpenPriority,
    readScreen = deps.readLive,
  ): Promise<Prepared | { absent: true } | null> {
    const ready = cached(boardScreenId, versionHint);
    if (ready) return ready;
    return queue.request(boardScreenId, priority, async () => {
      const again = cached(boardScreenId, versionHint);
      if (again) return again;
      const read = await readScreen(boardScreenId);
      if (read.status === "absent") return { absent: true as const };
      if (read.status !== "ok") return null;
      boardToScreen.set(boardScreenId, read.screenId);
      const hit = compiled.get(read.versionId);
      if (hit) return hit;
      const prepared: Prepared = { versionId: read.versionId, screenId: read.screenId, source: read.source };
      prepared.screen = await compileForOpen(read.source);
      remember(boardScreenId, prepared);
      return prepared;
    });
  }

  function withSession(id: string, run: (session: LiveSession) => Promise<unknown>): Promise<unknown> {
    const session = sessions.get(id);
    return session ? run(session) : Promise.resolve(failure(GONE));
  }

  // Saves what the screen is now, once, after the last change has had 2 seconds to settle.
  function scheduleSave(session: LiveSession): void {
    clearTimeout(session.timer);
    session.timer = session.screenId === null ? undefined : setTimeout(() => {
      session.timer = undefined;
      void save(session);
    }, SAVE_DELAY_MS);
  }

  function save(session: LiveSession): Promise<SaveOutcome> {
    clearTimeout(session.timer);
    session.timer = undefined;
    return session.persist(async (): Promise<SaveOutcome> => {
      const { screenId } = session;
      if (screenId === null || sameFiles(session.files, session.saved)) return { status: "unchanged" };
      const files: Files = { ...session.files };
      try {
        const reply = await deps.saveScreenVersion({
          screenId, baseVersionId: session.base, files, kind: session.kind, entry: session.entry,
          links: await deps.compiler.links(files),
        });
        if (reply.status === "saved") {
          rememberSaved(session, reply.versionId);
          session.saved = files;
          session.base = reply.versionId;
          return { status: "saved", versionId: reply.versionId };
        }
        if (reply.status === "conflict") {
          if (session.base) {
            forget(session.base);
          }
          return { status: "conflict" };
        }
      } catch {
        // Falls through: a lost save is reported like a refused one.
      }
      return { status: "error", message: NOT_SAVED };
    });
  }

  function settle(): Promise<void> {
    return Promise.all([...sessions.values()].map((session) => save(session))).then(() => undefined);
  }

  // A flow occupies one slot. Evicting individual members would break Edit after four screens.
  function admit(session: LiveSession): void {
    sessions.set(session.id, session);
    const groups = new Set(Array.from(sessions.values(), item => item.group ?? item.id));
    if (groups.size <= MAX_OPEN_GROUPS) return;
    const oldest = groups.values().next().value;
    for (const other of sessions.values()) {
      if ((other.group ?? other.id) !== oldest) continue;
      sessions.delete(other.id);
      void save(other);
    }
  }

  async function openFlow(input: z.infer<typeof Schemas.openFlow>) {
    const { screens } = input;
    const ids = screens.map(screen => screen.boardScreenId);
    if (input.roomId !== roomId || new Set(ids).size !== ids.length) return failure(LOAD_FAILED);
    const runtime = await sharedRuntime();
    const fromDisk = ({ versionId, cached }: typeof screens[number]) =>
      versionId && cached?.runtimeHash === runtime.hash && !replaced.has(versionId);
    const wanted = screens.filter(screen => !fromDisk(screen) && needsRead(screen.boardScreenId, screen.versionId))
      .map(screen => screen.boardScreenId);
    let batch: Promise<LiveReadResult[]> | undefined;
    const read = async (id: string): Promise<LiveReadResult> => {
      if (!batch) {
        const records = input.preRead === undefined ? undefined : parseLiveFlow(input.preRead, wanted);
        batch = records ? Promise.resolve(records) : deps.readFlow(wanted);
      }
      return (await batch)[wanted.indexOf(id)] ?? { status: "error" };
    };
    const pages = await Promise.all(screens.map(async screen => {
      const { boardScreenId, versionId, cached: page } = screen;
      const screenId = designScreenIdFromBoardId(boardScreenId);
      const key = screenId && deps.screenKey(screenId);
      if (!screenId || !key) throw new LiveFailure(LOAD_FAILED);
      if (page && versionId && fromDisk(screen)) {
        const prepared = { screenId, versionId, source: page.source };
        return { boardScreenId, key, prepared, document: page.document, documentless: true };
      }
      const prepared = await load(boardScreenId, versionId, "now", read);
      if (!prepared || "absent" in prepared || prepared.screenId !== screenId) throw new LiveFailure(LOAD_FAILED);
      return { boardScreenId, key, prepared, document: await documentFor(prepared, runtime), documentless: false };
    }));
    // Admit only after all the screens have compiled.
    const group = crypto.randomUUID();
    const host = flowHost(pages.map(({ boardScreenId, key, document }) => ({ boardScreenId, key, document })), EXTERNAL_CSP);
    return {
      status: "ok", host,
      screens: pages.map(({ boardScreenId, prepared, document, documentless }) => ({
        boardScreenId, ...opened(prepared, document, documentless, runtime, group),
      })),
    };
  }

  return {
    needsRead,
    runtime: handler(z.undefined(), async () => ({ status: "ok", ...await sharedRuntime() })),
    openFlow: handler(Schemas.openFlow, openFlow),
    open: handler(Schemas.open, async (input) => {
      if (input.roomId !== roomId) return failure(LOAD_FAILED);
      const [loaded, runtime] = await Promise.all([
        load(input.boardScreenId, input.versionId, input.priority ?? "now", async id => {
          const read = input.preRead === undefined ? undefined : parseLiveScreen(input.preRead, id);
          return read && read.status !== "error" ? read : deps.readLive(id);
        }),
        input.runtime === "external" ? sharedRuntime() : undefined,
      ]);
      if (!loaded) return failure(LOAD_FAILED);
      if ("absent" in loaded) {
        if (input.boardHtml === undefined) return failure(LOAD_FAILED);
        const source: ScreenSource = { kind: "html", entry: "index.html", files: { "index.html": input.boardHtml } };
        const rendered = await render(source, runtime);
        if (!rendered.ok) return failure(rendered.errors[0] ?? LOAD_FAILED);
        const session = createSession({
          id: crypto.randomUUID(), kind: source.kind, entry: source.entry,
          screenId: null, base: null, files: source.files, document: rendered.document,
        });
        admit(session);
        return {
          status: "ok", session: session.id, document: rendered.document, kind: source.kind,
          files: source.files, entry: source.entry, editable: false, runtimeHash: runtime?.hash,
        };
      }
      return opened(loaded, await documentFor(loaded, runtime), !!input.documentless && input.versionId === loaded.versionId, runtime);
    }),

    warm: handler(Schemas.warm, async (input) => {
      if (input.roomId !== roomId) return { status: "ok" };
      await Promise.all(input.screens.map(async (screen) => {
        try {
          await load(screen.boardScreenId, screen.versionId, "warm");
        } catch {
          // This screen can still be opened when the person reaches it.
        }
      }));
      return { status: "ok" };
    }),

    boost: handler(Schemas.boost, async (input) => {
      queue.promote(input.boardScreenId);
      return { status: "ok" };
    }),

    inspect: handler(Schemas.inspect, (input) => withSession(input.session, (session) => session.ops(async () => {
      const fields = await compilerCall(() => deps.compiler.inspect(session.files, input.src));
      return {
        status: "ok", fields, label: elementLabel(session.files, input.src, fields), tag: elementTagName(session.files, input.src),
      };
    }))),

    tweak: handler(Schemas.tweak, (input) => withSession(input.session, (session) => session.ops(async () => {
      if (session.screenId === null) return failure(READ_ONLY);
      const edit = await compilerCall(() => deps.compiler.tweak(session.files, input.src, input.tweak));
      if (!edit.ok) return { status: "blocked", reason: edit.reason };
      // A tweak that leaves code which no longer builds is refused, not kept.
      const source: ScreenSource = { kind: session.kind, entry: session.entry, files: edit.files };
      const rendered = ScreenSourceSchema.safeParse(source).success ? await render(source) : null;
      if (!rendered?.ok) return { status: "blocked", reason: "not-literal" };
      // The tag is a byte range. A text edit grows or shrinks that element, so the Mac
      // needs the new range or its next tweak lands on the wrong place.
      const file = parseElementTag(input.src)?.file;
      const before = file && Object.hasOwn(session.files, file) ? session.files[file].length : null;
      const after = file && Object.hasOwn(edit.files, file) ? edit.files[file].length : null;
      const src = before !== null && after !== null ? shiftTag(input.src, after - before) : input.src;
      recordChange(session, edit.files, rendered.document);
      scheduleSave(session);
      return { status: "ok", document: rendered.document, src, ...historyFlags(session) };
    }))),

    history: handler(Schemas.history, (input) => withSession(input.session, (session) => session.ops(async () => {
      const before = session.files;
      const files = historyTarget(session, input.direction);
      const moved = (next: Files) => (input.src ? remapTag(before, next, input.src) : undefined);
      if (!files) return { status: "ok", document: session.document, src: moved(before), ...historyFlags(session) };
      const rendered = await render({ kind: session.kind, entry: session.entry, files });
      if (!rendered.ok) return failure(rendered.errors[0]);
      stepHistory(session, input.direction, rendered.document);
      scheduleSave(session);
      return { status: "ok", document: rendered.document, src: moved(session.files), ...historyFlags(session) };
    }))),

    setCode: handler(Schemas.setCode, (input) => withSession(input.session, (session) => session.ops(async () => {
      if (session.screenId === null) return failure(READ_ONLY);
      if (sameFiles(input.files, session.files)) return { status: "ok", document: session.document };
      const source: ScreenSource = { kind: session.kind, entry: session.entry, files: input.files };
      if (!ScreenSourceSchema.safeParse(source).success) return { status: "compile-error", errors: [NO_COMPILE_REASON] };
      const rendered = await render(source);
      if (!rendered.ok) return { status: "compile-error", errors: rendered.errors };
      recordChange(session, input.files, rendered.document);
      scheduleSave(session);
      return { status: "ok", document: rendered.document };
    }))),

    // A failed save keeps the session, so the unsaved edits can be tried again.
    close: handler(Schemas.close, (input) => withSession(input.session, (session) => session.ops(async () => {
      const outcome = await save(session);
      if (outcome.status !== "error") sessions.delete(session.id);
      return outcome;
    }))),

    paste: handler(Schemas.paste, async (input) => {
      if (input.roomId !== roomId) return failure(PASTE_FAILED);
      // Far past the limit even after trimming and stripping stylesheets, so skip reading it all.
      if (input.code.length > MAX_SCREEN_SOURCE_BYTES * 4) return failure(tooLargeMessage(input.code.length));
      const detected = detectScreenKind(input.code);
      if (!detected.ok) return failure(detected.message);
      const built = buildPastedSource(input.code, detected.kind);
      if (!built.ok) return failure(built.message);
      const formFactor = FORM_FACTORS[input.formFactor];
      // The board and its picture are the Mac's to place; only the saving is the page's.
      const created = await createPastedScreen({
        roomId, create: deps.paste.create,
        view: { scrollX: 0, scrollY: 0, zoom: 1, width: 0, height: 0 },
        store: { set: () => true }, addFrame: () => {}, wake: () => {},
      }, { name: input.name, source: built.source, formFactor });
      if (created.status !== "created") return failure(PASTE_FAILED);
      // The website names the screen a moment later. A failure leaves the placeholder.
      void deps.nameScreen?.({ screenId: created.screenId, placeholder: input.name, source: built.source })
        .catch(() => undefined);
      const size = frameSizeForFormFactor(formFactor);
      return { status: "created", boardScreenId: created.boardScreenId, width: size.w, height: size.h };
    }),
    settle,
  };
}
