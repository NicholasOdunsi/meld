import { packages } from "@babel/standalone";
import type { NodePath, types as t } from "@babel/core";
import postcss from "postcss";
import type { ChildNode, Declaration } from "postcss";
import type { Failure } from "./edit-session";
import type { ElementRange } from "./locate-element";

// Looked up in this order. setToken rewrites the first declaration of the name across these files.
export const TOKEN_FILES = [
  "app/globals.css",
  "src/app/globals.css",
  "src/index.css",
  "src/styles/globals.css",
  "styles/globals.css",
] as const;

export type TokenKind = "colour" | "font" | "other";
export type Token = { name: string; value: string; kind: TokenKind; file: string };

type ClassForm =
  | { kind: "string"; quote: "\"" | "'" }
  | { kind: "template" }
  | { kind: "expr-string"; quote: "\"" | "'" };

const COLOUR_NAME = /color|colour|background|foreground|primary|accent/i;
const FONT_NAME = /font/i;
const HEX = /^#(?:[0-9a-f]{3}|[0-9a-f]{4}|[0-9a-f]{6}|[0-9a-f]{8})$/i;
const COLOUR_FUNCTION = /^(?:rgba?|hsla?|oklch)\([^)]*\d[^)]*\)$/i;

function parse(source: string): t.File | null {
  try {
    return packages.parser.parse(source, {
      sourceType: "unambiguous",
      plugins: ["typescript", "jsx"],
    });
  } catch {
    return null;
  }
}

function findElement(source: string, range: ElementRange): t.JSXElement | null {
  const ast = parse(source);
  if (!ast) return null;
  let found: t.JSXElement | null = null;
  packages.traverse.default(ast, {
    JSXElement(nodePath: NodePath<t.JSXElement>) {
      const node = nodePath.node;
      if (node.start !== range.start || node.end !== range.end) return;
      found = node;
      nodePath.stop();
    },
  });
  return found;
}

function classAttribute(node: t.JSXElement): t.JSXAttribute | null {
  for (const attr of node.openingElement.attributes) {
    if (attr.type !== "JSXAttribute") continue;
    if (attr.name.type === "JSXIdentifier" && attr.name.name === "className") return attr;
  }
  return null;
}

function quoteOf(source: string, node: t.StringLiteral): "\"" | "'" {
  return source[node.start ?? -1] === "'" ? "'" : "\"";
}

// A literal class list is className="…" or className={`…`} with no ${}. cn() and variables are not.
function literalClass(source: string, attr: t.JSXAttribute): { value: string; form: ClassForm } | "not-literal" {
  const value = attr.value;
  if (!value) return "not-literal";
  if (value.type === "StringLiteral") return { value: value.value, form: { kind: "string", quote: quoteOf(source, value) } };
  if (value.type !== "JSXExpressionContainer" || value.expression.type === "JSXEmptyExpression") return "not-literal";
  const expression = value.expression;
  if (expression.type === "StringLiteral") return { value: expression.value, form: { kind: "expr-string", quote: quoteOf(source, expression) } };
  if (expression.type === "TemplateLiteral" && expression.expressions.length === 0) {
    const quasi = expression.quasis[0];
    return { value: quasi?.value.cooked ?? quasi?.value.raw ?? "", form: { kind: "template" } };
  }
  return "not-literal";
}

function splitClasses(value: string): string[] {
  return value.split(/\s+/).filter((part) => part.length > 0);
}

function renderClassName(value: string, form: ClassForm): string {
  const text = value.replace(/\\/g, "\\\\");
  if (form.kind === "template") return `className={\`${text}\`}`;
  if (form.kind === "expr-string") return `className={${form.quote}${text}${form.quote}}`;
  return `className=${form.quote}${text}${form.quote}`;
}

function insertClassName(source: string, node: t.JSXElement, rendered: string): string | Failure {
  const open = node.openingElement;
  if (open.start == null || open.end == null) return "not-found";
  const text = source.slice(open.start, open.end);
  const gt = text.lastIndexOf(">");
  if (gt < 0) return "not-found";
  let at = gt;
  if (text[at - 1] === "/") at -= 1;
  const previous = text[at - 1] ?? "";
  const needsSpace = previous !== "" && !/\s/.test(previous);
  const inserted = `${needsSpace ? " " : ""}${rendered}${text[at] === "/" ? " " : ""}`;
  const absolute = open.start + at;
  return source.slice(0, absolute) + inserted + source.slice(absolute);
}

export function readClasses(source: string, range: ElementRange): { ok: true; classes: string[] } | { ok: false; reason: Failure } {
  const node = findElement(source, range);
  if (!node) return { ok: false, reason: "not-found" };
  const attr = classAttribute(node);
  if (!attr) return { ok: true, classes: [] };
  const literal = literalClass(source, attr);
  if (literal === "not-literal") return { ok: false, reason: "not-literal" };
  return { ok: true, classes: splitClasses(literal.value) };
}

export function writeClasses(source: string, range: ElementRange, classes: string[]): string | Failure {
  const node = findElement(source, range);
  if (!node) return "not-found";
  const text = classes.join(" ");
  const attr = classAttribute(node);
  if (!attr) return insertClassName(source, node, `className="${text}"`);
  const literal = literalClass(source, attr);
  if (literal === "not-literal") return "not-literal";
  if (attr.start == null || attr.end == null) return "not-found";
  return source.slice(0, attr.start) + renderClassName(text, literal.form) + source.slice(attr.end);
}

type Hit = { decl: Declaration; suffix: string };

// Direct custom properties of :root, .dark, and @theme / @theme inline. Nested rules stay nested.
function visit(nodes: readonly ChildNode[] | undefined, suffix: string | null, hits: Hit[]): void {
  if (!nodes) return;
  for (const node of nodes) {
    if (node.type === "decl") {
      if (suffix !== null && node.prop.startsWith("--")) hits.push({ decl: node, suffix });
      continue;
    }
    if (node.type === "rule") {
      const selector = node.selector.trim();
      const next = selector === ":root" ? "" : selector === ".dark" ? " (dark)" : null;
      visit(node.nodes, next, hits);
      continue;
    }
    if (node.type === "atrule") {
      const params = node.params.trim();
      const theme = node.name === "theme" && (params === "" || params === "inline");
      visit(node.nodes, theme ? "" : null, hits);
    }
  }
}

function tokenHits(css: string): Hit[] | null {
  try {
    const hits: Hit[] = [];
    visit(postcss.parse(css).nodes, null, hits);
    return hits;
  } catch {
    return null;
  }
}

function isColourValue(value: string): boolean {
  const trimmed = value.trim();
  return HEX.test(trimmed) || COLOUR_FUNCTION.test(trimmed);
}

// A colour value or a colour-ish name wins over a font name. Otherwise a font name, then other.
function kindFor(prop: string, value: string): TokenKind {
  if (isColourValue(value) || COLOUR_NAME.test(prop)) return "colour";
  if (FONT_NAME.test(prop)) return "font";
  return "other";
}

export function parseTokens(css: string, file: string): Token[] {
  const hits = tokenHits(css);
  if (!hits) return [];
  return hits.map(({ decl, suffix }) => ({
    name: decl.prop + suffix,
    value: decl.value.trim(),
    kind: kindFor(decl.prop, decl.value),
    file,
  }));
}

function replaceValue(css: string, decl: Declaration, value: string): string | null {
  const start = decl.source?.start?.offset;
  const end = decl.source?.end?.offset;
  if (start == null || end == null) return null;
  const between = decl.raws.between ?? ":";
  const from = start + decl.prop.length + between.length;
  const current = decl.value.trim();
  if (current && css.startsWith(current, from)) return css.slice(0, from) + value + css.slice(from + current.length);
  const raw = decl.raws.value?.raw;
  if (raw && css.startsWith(raw, from)) return css.slice(0, from) + value + css.slice(from + raw.length);
  const slice = css.slice(start, end);
  const semicolon = slice.endsWith(";") ? ";" : "";
  const important = decl.important ? (typeof decl.raws.important === "string" ? decl.raws.important : " !important") : "";
  return css.slice(0, start) + `${decl.prop}${between}${value}${important}${semicolon}` + css.slice(end);
}

export function replaceToken(css: string, name: string, value: string): string | null {
  const hits = tokenHits(css);
  if (!hits) return null;
  const hit = hits.find((item) => item.decl.prop === name);
  if (!hit) return null;
  return replaceValue(css, hit.decl, value);
}
