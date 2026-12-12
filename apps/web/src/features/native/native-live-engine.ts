import { z } from "zod";
import { frameSizeForFormFactor, type FormFactor } from "@meld/prototype";
import { assembleScreenDocument } from "@meld/screen-runtime/document";
import { FIELDS, MAX_TEXT_RUNS } from "@meld/screen-runtime/edit/types";
import { MAX_SCREEN_SOURCE_BYTES, ScreenFilesSchema, ScreenSourceSchema, type ScreenSource } from "@meld/screen-runtime/source";
import { MAX_SCREEN_HTML_CHARS } from "@/features/canvas-excalidraw/board-persistence";
import { FRAME_CSP } from "@/features/canvas-excalidraw/frame-document";
import { parseElementTag, remapTag } from "@/features/canvas-excalidraw/live/element-tag";
import { shiftTag } from "@/features/canvas-excalidraw/live/element-session";
import { resolveLiveSource } from "@/features/canvas-excalidraw/live/live-source";
import type { ScreenCompiler } from "@/features/canvas-excalidraw/live/screen-compiler";
import { createPastedScreen, type PasteDeps } from "@/features/canvas-excalidraw/paste/create-pasted-screen";
import { detectScreenKind } from "@/features/canvas-excalidraw/paste/detect-kind";
import { buildPastedSource, tooLargeMessage } from "@/features/canvas-excalidraw/paste/paste-source";
import type { readBoardConversion, readScreenSource, saveScreenVersion } from "@/features/design/canvas-screen-source";
import {
  createSession, describeIssue, elementLabel, elementTagName, historyFlags, historyTarget, recordChange, sameFiles, stepHistory,
  type Files, type LiveSession,
} from "./native-live-session";

// The page's half of a live screen on the Mac board. Swift opens a screen here,
// shows the compiled document in its own web view, and sends tweaks and code
// edits back. The compiling, editing and saving all reuse what the web Canvas
// already does. Every answer is a JSON string, like the board handlers.
export type LiveEngineHandlers = {
  // boardScreenId is the id in the board link, e.g. "ds-<uuid>" or a board-only id.
  open(input: { roomId: string; boardScreenId: string; boardHtml?: string }): Promise<string>;
  //  → { status: "ok", session: string, document: string, kind: "html" | "react", files: Record<string,string>, entry: string, editable: boolean }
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
  paste(input: { roomId: string; name: string; code: string; formFactor: "phone" | "tablet" | "desktop" }): Promise<string>;
  //  → { status: "created", boardScreenId: string, width: number, height: number } | { status: "error", message: string }
};
type Field = (typeof FIELDS)[number];

export type LiveEngineDeps = {
  readSource: typeof readScreenSource;
  saveScreenVersion: typeof saveScreenVersion;
  // Finds the design screen behind a board-only screen. Without it, board-only screens open read-only.
  readConversion?: typeof readBoardConversion;
  loadLegacy: (screenId: string, versionId: string) => Promise<string | null>;
  paste: Pick<PasteDeps, "create">;
  // Best-effort name, as the web paste dialog does. Absent in tests.
  nameScreen?: (input: { screenId: string; placeholder: string; source: ScreenSource }) => Promise<unknown>;
  compiler: ScreenCompiler;
  // The vendored runtime that goes inside every live document.
  runtimeBundle: () => Promise<string>;
  now: () => number;
};

const MAX_SESSIONS = 4;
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
  open: z.object({ roomId: z.string().uuid(), boardScreenId: BoardId, boardHtml: z.string().max(MAX_SCREEN_HTML_CHARS).optional() }).strict(),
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

export function createLiveEngine(roomId: string, deps: LiveEngineDeps): LiveEngine {
  const sessions = new Map<string, LiveSession>();

  // Validates the input, then answers with JSON. Nothing escapes as an exception.
  function handler<S extends z.ZodType>(schema: S, run: (input: z.infer<S>) => Promise<unknown>) {
    return async (input: unknown): Promise<string> => {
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
  const render = (source: ScreenSource): Promise<Rendered> => compilerCall(async () => {
    const result = await deps.compiler.compile(source, { tagElements: true });
    if (!result.ok) return { ok: false, errors: result.errors.length ? result.errors.map(describeIssue) : [NO_COMPILE_REASON] };
    return { ok: true, document: assembleScreenDocument(result.screen, { csp: FRAME_CSP, runtimeBundle: await deps.runtimeBundle() }) };
  });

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
          session.saved = files;
          session.base = reply.versionId;
          return { status: "saved", versionId: reply.versionId };
        }
        if (reply.status === "conflict") return { status: "conflict" };
      } catch {
        // Falls through: a lost save is reported like a refused one.
      }
      return { status: "error", message: NOT_SAVED };
    });
  }

  // The oldest session is saved (if it has unsaved changes) and dropped.
  function settle(): Promise<void> {
    return Promise.all([...sessions.values()].map((session) => save(session))).then(() => undefined);
  }

  function admit(session: LiveSession): void {
    sessions.set(session.id, session);
    if (sessions.size <= MAX_SESSIONS) return;
    let oldest: LiveSession | undefined;
    for (const other of sessions.values()) if (other !== session && (!oldest || other.openedAt < oldest.openedAt)) oldest = other;
    if (!oldest) return;
    sessions.delete(oldest.id);
    void save(oldest);
  }

  return {
    open: handler(Schemas.open, async (input) => {
      if (input.roomId !== roomId) return failure(LOAD_FAILED);
      const { boardScreenId, boardHtml } = input;
      const resolved = await resolveLiveSource(boardScreenId, {
        roomId,
        canEdit: true,
        store: { get: (id) => (boardHtml !== undefined && id === boardScreenId ? { id, rev: 0, html: boardHtml } : undefined) },
        readSource: deps.readSource,
        readConversion: deps.readConversion,
        loadLegacy: deps.loadLegacy,
      });
      if (!resolved) return failure(LOAD_FAILED);
      const rendered = await render(resolved.source);
      if (!rendered.ok) return failure(rendered.errors[0]);
      const { source, target } = resolved;
      // A board-only screen with no design screen behind it has nowhere to save to: read-only.
      const saveTarget = target && target.kind !== "board" ? target : null;
      const session = createSession({
        id: crypto.randomUUID(), openedAt: deps.now(), kind: source.kind, entry: source.entry,
        screenId: saveTarget?.screenId ?? null, base: saveTarget?.versionId ?? null, files: source.files, document: rendered.document,
      });
      admit(session);
      return {
        status: "ok", session: session.id, document: rendered.document, kind: source.kind,
        files: source.files, entry: source.entry, editable: saveTarget !== null,
      };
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
