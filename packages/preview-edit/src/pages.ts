import { promises as fs } from "node:fs";
import path from "node:path";

export type Page = { route: string; file: string };

const APP_PAGE = /^page\.(tsx|jsx|ts|js)$/;
const PAGE_EXT = /\.(tsx|jsx|ts|js)$/;
const SKIP_PAGE = new Set(["_app", "_document", "_error"]);
const MAX_PAGES = 200;

function isGroup(segment: string): boolean {
  return segment.startsWith("(") && segment.endsWith(")");
}

// Catch-all before a single [param], so `[...all]` is `*` and not `:...all`.
function dynamic(segment: string): string {
  if (/^\[\[\.\.\.[^\]]+\]\]$/.test(segment)) return "*";
  if (/^\[\.\.\.[^\]]+\]$/.test(segment)) return "*";
  const param = /^\[([^\]]+)\]$/.exec(segment);
  if (param?.[1]) return `:${param[1]}`;
  return segment;
}

function segmentsOf(file: string, rootDir: string): string[] | null {
  const prefix = `${rootDir}/`;
  if (!file.startsWith(prefix)) return null;
  return file.slice(prefix.length).split("/");
}

function appRoute(file: string, rootDir: string): string | null {
  const parts = segmentsOf(file, rootDir);
  if (!parts) return null;
  const base = parts.pop();
  if (!base || !APP_PAGE.test(base)) return null;
  const route = parts.filter((part) => !isGroup(part) && !part.startsWith("@")).map(dynamic);
  return `/${route.join("/")}`;
}

function pagesRoute(file: string, rootDir: string): string | null {
  const parts = segmentsOf(file, rootDir);
  if (!parts || parts[0] === "api") return null;
  const base = parts.pop();
  if (!base || !PAGE_EXT.test(base)) return null;
  const name = base.replace(PAGE_EXT, "");
  if (SKIP_PAGE.has(name)) return null;
  if (name !== "index") parts.push(name);
  return `/${parts.map(dynamic).join("/")}`;
}

function byRoute(a: Page, b: Page): number {
  if (a.route !== b.route) return a.route < b.route ? -1 : 1;
  if (a.file !== b.file) return a.file < b.file ? -1 : 1;
  return 0;
}

function limit(pages: Page[]): Page[] {
  return [...pages].sort(byRoute).slice(0, MAX_PAGES);
}

async function realInside(rootReal: string, rel: string): Promise<string | null> {
  const real = await fs.realpath(path.join(rootReal, rel)).catch(() => null);
  if (!real || (real !== rootReal && !real.startsWith(rootReal + path.sep))) return null;
  return real;
}

async function isDirectory(rootReal: string, rel: string): Promise<boolean> {
  const real = await realInside(rootReal, rel);
  if (!real) return false;
  const stat = await fs.stat(real).catch(() => null);
  return stat?.isDirectory() === true;
}

async function isFile(rootReal: string, rel: string): Promise<boolean> {
  const real = await realInside(rootReal, rel);
  if (!real) return false;
  const stat = await fs.stat(real).catch(() => null);
  return stat?.isFile() === true;
}

async function walk(rootReal: string, dir: string, rel: string, seen: Set<string>): Promise<string[]> {
  const real = await fs.realpath(dir).catch(() => null);
  if (!real || seen.has(real)) return [];
  if (real !== rootReal && !real.startsWith(rootReal + path.sep)) return [];
  seen.add(real);
  const entries = await fs.readdir(dir, { withFileTypes: true }).catch(() => []);
  const files: string[] = [];
  for (const entry of entries) {
    if (entry.name === "node_modules" || entry.name === ".git") continue;
    const childRel = `${rel}/${entry.name}`;
    const abs = path.join(dir, entry.name);
    if (entry.isSymbolicLink()) {
      const target = await fs.realpath(abs).catch(() => null);
      if (!target || seen.has(target) || (target !== rootReal && !target.startsWith(rootReal + path.sep))) continue;
      const stat = await fs.stat(target).catch(() => null);
      if (!stat) continue;
      if (stat.isDirectory()) files.push(...await walk(rootReal, abs, childRel, seen));
      else if (stat.isFile()) files.push(childRel);
      continue;
    }
    if (entry.isDirectory()) files.push(...await walk(rootReal, abs, childRel, seen));
    else if (entry.isFile()) files.push(childRel);
  }
  return files;
}

async function collect(rootReal: string, dir: string, kind: "app" | "pages"): Promise<Page[]> {
  const files = await walk(rootReal, path.join(rootReal, dir), dir, new Set());
  const pages: Page[] = [];
  for (const file of files) {
    const route = kind === "app" ? appRoute(file, dir) : pagesRoute(file, dir);
    if (route) pages.push({ route, file });
  }
  return pages;
}

export async function listPages(root: string): Promise<Page[]> {
  const rootReal = await fs.realpath(root).catch(() => null);
  if (!rootReal) return [];
  for (const dir of ["app", "src/app"]) {
    if (await isDirectory(rootReal, dir)) return limit(await collect(rootReal, dir, "app"));
  }
  for (const dir of ["pages", "src/pages"]) {
    if (await isDirectory(rootReal, dir)) return limit(await collect(rootReal, dir, "pages"));
  }
  if (await isFile(rootReal, "index.html")) return [{ route: "/", file: "index.html" }];
  if (await isFile(rootReal, "src/main.tsx")) return [{ route: "/", file: "src/main.tsx" }];
  return [];
}
