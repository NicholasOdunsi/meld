import { randomUUID } from "node:crypto";
import { promises as fs } from "node:fs";
import path from "node:path";
import { FIELDS } from "@meld/screen-runtime/edit/types";
import { z } from "zod";
import { apply, inspect, restore, type Change, type Failure, type Source as SourcePoint } from "./edit-session";
import { locateElementAt, type ElementRange } from "./locate-element";
import { listPages } from "./pages";
import { parseTokens, readClasses, replaceToken, TOKEN_FILES, writeClasses } from "./project-styles";
import { snippet } from "./snippets";
import { insertElement, moveElement, removeElement, type InsertPosition, type MovePosition } from "./structure";

const Source = z.object({
  file: z.string().min(1).max(300),
  line: z.number().int().positive(),
  column: z.number().int().positive(),
  fuzzy: z.boolean().optional(),
}).strict();

const Request = z.discriminatedUnion("op", [
  z.object({ op: z.literal("inspect"), root: z.string().min(1), src: Source }).strict(),
  z.object({
    op: z.literal("apply"), root: z.string().min(1), src: Source,
    tweak: z.object({ field: z.enum(FIELDS), value: z.string().max(2000), index: z.number().int().min(0).optional() }).strict(),
  }).strict(),
  z.object({
    op: z.literal("restore"), root: z.string().min(1),
    files: z.array(z.object({ path: z.string().min(1).max(300), expect: z.string(), contents: z.string() }).strict()).min(1).max(20),
  }).strict(),
  z.object({ op: z.literal("remove"), root: z.string().min(1), src: Source }).strict(),
  z.object({
    op: z.literal("move"), root: z.string().min(1), src: Source,
    target: Source, position: z.enum(["before", "after", "inside-start", "inside-end"]),
  }).strict(),
  z.object({
    op: z.literal("insert"), root: z.string().min(1), src: Source,
    snippet: z.enum(["text", "box", "image", "button"]), position: z.enum(["after", "inside-end"]),
  }).strict(),
  z.object({ op: z.literal("classes"), root: z.string().min(1), src: Source }).strict(),
  z.object({
    op: z.literal("setClasses"), root: z.string().min(1), src: Source,
    classes: z.array(z.string().regex(/^[^\s"'`{}<>]{1,80}$/)).max(60),
  }).strict(),
  z.object({ op: z.literal("tokens"), root: z.string().min(1) }).strict(),
  z.object({
    op: z.literal("setToken"), root: z.string().min(1),
    name: z.string().regex(/^--[a-zA-Z0-9-_]{1,60}$/),
    value: z.string().max(200).refine((value) => !/[;{}]/.test(value)),
  }).strict(),
  z.object({ op: z.literal("pages"), root: z.string().min(1) }).strict(),
]);

const REJECTED = { ok: false, reason: "not-found" } as const;

const MAX_FILE_CHARS = 200_000;
const JSX_FILE = /\.(tsx|jsx|js)$/;
const CSS_FILE = /\.css$/;
const DEPENDENCY_FIELDS = ["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"] as const;

type Resolved = { absolute: string; relative: string };
type EditResult = { ok: true; changes: Change[] } | { ok: false; reason: Failure | "other-file" };

// Same containment rules as edit-session.apply. Structural edits are pure, so the wrapper owns the root, size and write.
async function resolveInRoot(root: string, file: string): Promise<Resolved | null> {
  const realRoot = await fs.realpath(root).catch(() => null);
  if (!realRoot) return null;
  const lexical = (base: string) => path.relative(base, file);
  const escapes = (rel: string) => !rel || rel.startsWith("..") || path.isAbsolute(rel);
  let candidate = path.isAbsolute(file) ? lexical(realRoot) : path.normalize(file);
  if (path.isAbsolute(file) && escapes(candidate)) candidate = lexical(path.resolve(root));
  if (!candidate || candidate.startsWith("..") || path.isAbsolute(candidate)) return null;
  if (candidate.split(path.sep).includes("node_modules") || !JSX_FILE.test(candidate)) return null;
  const real = await fs.realpath(path.join(realRoot, candidate)).catch(() => null);
  if (!real || !real.startsWith(realRoot + path.sep)) return null;
  const relative = path.relative(realRoot, real);
  if (relative.split(path.sep).includes("node_modules") || !JSX_FILE.test(relative)) return null;
  return { absolute: real, relative };
}

// Same containment rules as resolveInRoot, for stylesheets. Only setToken writes one.
async function resolveCssInRoot(root: string, file: string): Promise<Resolved | null> {
  const realRoot = await fs.realpath(root).catch(() => null);
  if (!realRoot) return null;
  const lexical = (base: string) => path.relative(base, file);
  const escapes = (rel: string) => !rel || rel.startsWith("..") || path.isAbsolute(rel);
  let candidate = path.isAbsolute(file) ? lexical(realRoot) : path.normalize(file);
  if (path.isAbsolute(file) && escapes(candidate)) candidate = lexical(path.resolve(root));
  if (!candidate || candidate.startsWith("..") || path.isAbsolute(candidate)) return null;
  if (candidate.split(path.sep).includes("node_modules") || !CSS_FILE.test(candidate)) return null;
  const real = await fs.realpath(path.join(realRoot, candidate)).catch(() => null);
  if (!real || !real.startsWith(realRoot + path.sep)) return null;
  const relative = path.relative(realRoot, real);
  if (relative.split(path.sep).includes("node_modules") || !CSS_FILE.test(relative)) return null;
  return { absolute: real, relative };
}

async function writeAtomically(file: string, contents: string): Promise<void> {
  const temporary = `${file}.${randomUUID()}.tmp`;
  try {
    await fs.writeFile(temporary, contents);
    await fs.rename(temporary, file);
  } finally {
    await fs.rm(temporary, { force: true });
  }
}

function findRange(text: string, file: string, src: SourcePoint): ElementRange | null {
  return locateElementAt(text, file, src.line, src.column)
    ?? (src.fuzzy && src.column > 1 ? locateElementAt(text, file, src.line, src.column - 1) : null);
}

async function readEditable(root: string, src: SourcePoint): Promise<{ resolved: Resolved; text: string; range: ElementRange } | Failure> {
  const resolved = await resolveInRoot(root, src.file);
  if (!resolved) return "outside-root";
  const text = await fs.readFile(resolved.absolute, "utf8").catch(() => null);
  if (text === null) return "not-found";
  if (text.length > MAX_FILE_CHARS) return "too-large";
  const range = findRange(text, resolved.relative, src);
  if (!range) return "not-found";
  return { resolved, text, range };
}

async function commit(resolved: Resolved, before: string, after: string): Promise<EditResult> {
  await writeAtomically(resolved.absolute, after);
  return { ok: true, changes: [{ path: resolved.relative, before, after }] };
}

// The pure editors return the whole file, or one of these reason strings. A rewritten
// module is never exactly a reason, so the two are told apart by the text itself.
function refused(result: string): { ok: false; reason: Failure } | null {
  if (result === "not-found" || result === "not-literal" || result === "too-large" || result === "outside-root" || result === "conflict") {
    return { ok: false, reason: result };
  }
  return null;
}

async function usesTailwind(root: string): Promise<boolean> {
  const text = await fs.readFile(path.join(root, "package.json"), "utf8").catch(() => null);
  if (!text) return false;
  try {
    const manifest = JSON.parse(text) as Record<string, unknown>;
    return DEPENDENCY_FIELDS.some((field) => {
      const deps = manifest[field];
      return !!deps && typeof deps === "object" && Object.hasOwn(deps, "tailwindcss");
    });
  } catch {
    return false;
  }
}

async function remove(root: string, src: SourcePoint): Promise<EditResult> {
  const found = await readEditable(root, src);
  if (typeof found === "string") return { ok: false, reason: found };
  const after = removeElement(found.text, found.range);
  const rejection = refused(after);
  if (rejection) return rejection;
  return commit(found.resolved, found.text, after);
}

async function move(root: string, src: SourcePoint, target: SourcePoint, position: MovePosition): Promise<EditResult> {
  const sourceFile = await resolveInRoot(root, src.file);
  if (!sourceFile) return { ok: false, reason: "outside-root" };
  const targetFile = await resolveInRoot(root, target.file);
  if (!targetFile) return { ok: false, reason: "outside-root" };
  if (sourceFile.relative !== targetFile.relative) return { ok: false, reason: "other-file" };
  const text = await fs.readFile(sourceFile.absolute, "utf8").catch(() => null);
  if (text === null) return { ok: false, reason: "not-found" };
  if (text.length > MAX_FILE_CHARS) return { ok: false, reason: "too-large" };
  const from = findRange(text, sourceFile.relative, src);
  const to = findRange(text, sourceFile.relative, target);
  if (!from || !to) return { ok: false, reason: "not-found" };
  const after = moveElement(text, from, to, position);
  const rejection = refused(after);
  if (rejection) return rejection;
  return commit(sourceFile, text, after);
}

async function insert(root: string, src: SourcePoint, kind: "text" | "box" | "image" | "button", position: InsertPosition): Promise<EditResult> {
  const found = await readEditable(root, src);
  if (typeof found === "string") return { ok: false, reason: found };
  const after = insertElement(found.text, found.range, snippet(kind, await usesTailwind(root)), position);
  const rejection = refused(after);
  if (rejection) return rejection;
  return commit(found.resolved, found.text, after);
}

async function classList(root: string, src: SourcePoint) {
  const found = await readEditable(root, src);
  if (typeof found === "string") return { ok: false as const, reason: found };
  return readClasses(found.text, found.range);
}

async function applyClasses(root: string, src: SourcePoint, classes: string[]) {
  const found = await readEditable(root, src);
  if (typeof found === "string") return { ok: false as const, reason: found };
  const after = writeClasses(found.text, found.range, classes);
  const rejection = refused(after);
  if (rejection) return rejection;
  return commit(found.resolved, found.text, after);
}

async function readStylesheet(root: string, file: string): Promise<{ resolved: Resolved; text: string } | "too-large" | null> {
  const resolved = await resolveCssInRoot(root, file);
  if (!resolved) return null;
  const text = await fs.readFile(resolved.absolute, "utf8").catch(() => null);
  if (text === null) return null;
  if (text.length > MAX_FILE_CHARS) return "too-large";
  return { resolved, text };
}

async function tokenList(root: string) {
  const tokens: { name: string; value: string; kind: "colour" | "font" | "other"; file: string }[] = [];
  for (const file of TOKEN_FILES) {
    const found = await readStylesheet(root, file);
    if (found === "too-large") return { ok: false as const, reason: "too-large" as const };
    if (!found) continue;
    tokens.push(...parseTokens(found.text, found.resolved.relative));
  }
  if (tokens.length === 0) return { ok: false as const, reason: "no-tokens" as const };
  return { ok: true as const, tokens };
}

async function applyToken(root: string, name: string, value: string) {
  for (const file of TOKEN_FILES) {
    const found = await readStylesheet(root, file);
    if (found === "too-large") return { ok: false as const, reason: "too-large" as const };
    if (!found) continue;
    const after = replaceToken(found.text, name, value);
    if (after === null) continue;
    return commit(found.resolved, found.text, after);
  }
  return { ok: false as const, reason: "no-tokens" as const };
}

export async function handle(request: unknown): Promise<unknown> {
  const parsed = Request.safeParse(request);
  if (!parsed.success) return REJECTED;
  const { data } = parsed;
  try {
    if (data.op === "inspect") return await inspect(data.root, data.src);
    if (data.op === "apply") return await apply(data.root, data.src, data.tweak);
    if (data.op === "remove") return await remove(data.root, data.src);
    if (data.op === "move") return await move(data.root, data.src, data.target, data.position);
    if (data.op === "insert") return await insert(data.root, data.src, data.snippet, data.position);
    if (data.op === "classes") return await classList(data.root, data.src);
    if (data.op === "setClasses") return await applyClasses(data.root, data.src, data.classes);
    if (data.op === "tokens") return await tokenList(data.root);
    if (data.op === "setToken") return await applyToken(data.root, data.name, data.value);
    if (data.op === "pages") return { ok: true, pages: await listPages(data.root) };
    return await restore(data.root, data.files);
  } catch {
    return REJECTED;
  }
}

async function main(): Promise<void> {
  const chunks: Buffer[] = [];
  for await (const chunk of process.stdin) chunks.push(chunk as Buffer);
  let request: unknown = null;
  try { request = JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { /* answered as rejected below */ }
  process.stdout.write(`${JSON.stringify(await handle(request))}\n`);
}

// Run only as the bundled helper, never when imported by a test.
if (process.argv[1]?.endsWith("edit-helper.mjs")) void main();
