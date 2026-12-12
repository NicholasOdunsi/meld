import type { CompileError } from "@meld/screen-runtime";
import type { Inspection } from "@meld/screen-runtime/edit/types";
import type { ScreenKind } from "@meld/screen-runtime/source";
import { parseElementTag } from "@/features/canvas-excalidraw/live/element-tag";

// Pure pieces of the live engine: one open screen's draft, its undo history and
// the little bits of formatting around it. Nothing here touches the network.

export type Files = Record<string, string>;
export type Chain = <T>(work: () => Promise<T>) => Promise<T>;
export type HistoryDirection = "undo" | "redo";

export type LiveSession = {
  id: string;
  openedAt: number;
  kind: ScreenKind;
  entry: string;
  // The design screen a save goes to. Null for a read-only screen.
  screenId: string | null;
  // The version the next save builds on.
  base: string | null;
  files: Files;
  // The files the server has, as far as this session knows.
  saved: Files;
  // The compiled page for `files`, so an undo with nothing to undo needs no compile.
  document: string;
  past: Files[];
  future: Files[];
  timer: ReturnType<typeof setTimeout> | undefined;
  // Everything that reads or changes the draft runs one after another on `ops`;
  // saves run one after another on `persist` so a slow save never holds up a tweak.
  ops: Chain;
  persist: Chain;
};

// One at a time, in arrival order, whatever happens to the earlier work.
export function createChain(): Chain {
  let tail: Promise<unknown> = Promise.resolve();
  return (work) => {
    const next = tail.then(work);
    tail = next.then(() => undefined, () => undefined);
    return next;
  };
}

export function sameFiles(left: Files, right: Files): boolean {
  const keys = Object.keys(left);
  return keys.length === Object.keys(right).length && keys.every((key) => Object.hasOwn(right, key) && left[key] === right[key]);
}

export function createSession(init: {
  id: string; openedAt: number; kind: ScreenKind; entry: string;
  screenId: string | null; base: string | null; files: Files; document: string;
}): LiveSession {
  return { ...init, files: { ...init.files }, saved: { ...init.files }, past: [], future: [], timer: undefined, ops: createChain(), persist: createChain() };
}

// A change the compiler accepted: it becomes the draft and a step in the history.
export function recordChange(session: LiveSession, files: Files, document: string): void {
  session.past.push(session.files);
  session.future.length = 0;
  session.files = { ...files };
  session.document = document;
}

export function historyTarget(session: LiveSession, direction: HistoryDirection): Files | null {
  return (direction === "undo" ? session.past : session.future).at(-1) ?? null;
}

export function stepHistory(session: LiveSession, direction: HistoryDirection, document: string): void {
  const [from, to] = direction === "undo" ? [session.past, session.future] : [session.future, session.past];
  const files = from.pop();
  if (!files) return;
  to.push(session.files);
  session.files = files;
  session.document = document;
}

export function historyFlags(session: LiveSession): { canUndo: boolean; canRedo: boolean } {
  return { canUndo: session.past.length > 0, canRedo: session.future.length > 0 };
}

export function describeIssue(issue: CompileError): string {
  if (!issue.file) return issue.message;
  return `${issue.file}${issue.line ? `:${issue.line}` : ""}: ${issue.message}`;
}

// The tag name the element is written with in its source, such as "img" or "Card". Null when unreadable.
export function elementTagName(files: Files, src: string): string | null {
  const tag = parseElementTag(src);
  if (!tag || !Object.hasOwn(files, tag.file)) return null;
  return /^<([A-Za-z][\w.-]{0,63})/.exec(files[tag.file].slice(tag.start, tag.end))?.[1] ?? null;
}

// What the panel calls the element: its text, or else its tag name.
export function elementLabel(files: Files, src: string, fields: Inspection): string {
  const text = fields?.text.value?.trim();
  if (text) return text.slice(0, 100);
  return elementTagName(files, src) ?? "Element";
}
