import { packages } from "@babel/standalone";
import type { NodePath, types as t } from "@babel/core";
import type { Failure } from "./edit-session";
import type { ElementRange } from "./locate-element";

export type MovePosition = "before" | "after" | "inside-start" | "inside-end";
export type InsertPosition = "after" | "inside-end";

type Hit = { node: t.JSXElement; parent: t.Node };
type Patch = { start: number; end: number; text: string };

// An element can be lifted only from a literal JSX parent. A return, a `.map`
// callback, or `{cond && …}` is generated markup, so the edit is refused.
function isLiteral(hit: Hit): boolean {
  return hit.parent.type === "JSXElement" || hit.parent.type === "JSXFragment";
}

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

function find(ast: t.Node, range: ElementRange): Hit | null {
  let hit: Hit | null = null;
  packages.traverse.default(ast, {
    JSXElement(path: NodePath<t.JSXElement>) {
      const node = path.node;
      if (node.start !== range.start || node.end !== range.end) return;
      hit = { node, parent: path.parent };
      path.stop();
    },
  });
  return hit;
}

function lineIndent(source: string, offset: number): string {
  const lineStart = source.lastIndexOf("\n", Math.max(0, offset - 1)) + 1;
  return /^[ \t]*/.exec(source.slice(lineStart))?.[0] ?? "";
}

function isBlankText(node: t.Node | undefined): node is t.JSXText {
  return !!node && node.type === "JSXText" && node.value.trim() === "";
}

function isContent(node: t.Node): boolean {
  return !(node.type === "JSXText" && node.value.trim() === "");
}

function childrenOf(node: t.Node): t.Node[] | null {
  if (node.type === "JSXElement" || node.type === "JSXFragment") return node.children;
  return null;
}

function bounds(node: t.JSXElement | t.JSXFragment): { openEnd: number; closeStart: number } | null {
  if (node.type === "JSXElement") {
    if (node.openingElement.selfClosing || !node.closingElement) return null;
    const openEnd = node.openingElement.end;
    const closeStart = node.closingElement.start;
    if (openEnd == null || closeStart == null) return null;
    return { openEnd, closeStart };
  }
  const openEnd = node.openingFragment.end;
  const closeStart = node.closingFragment.start;
  if (openEnd == null || closeStart == null) return null;
  return { openEnd, closeStart };
}

// Later lines keep the indent they had past the source line, shifted onto the
// destination indent. The first line is only `<…`, so the caller places it.
function reindent(raw: string, sourceIndent: string, destIndent: string): string {
  return raw.split("\n").map((line, index) => {
    if (index === 0) return line;
    if (line.trim() === "") return "";
    const current = /^[ \t]*/.exec(line)?.[0] ?? "";
    const extra = current.startsWith(sourceIndent) ? current.slice(sourceIndent.length) : "";
    return destIndent + extra + line.slice(current.length);
  }).join("\n");
}

function destinationIndent(source: string, target: Hit, position: MovePosition): string {
  const targetIndent = lineIndent(source, target.node.start ?? 0);
  if (position === "before" || position === "after") return targetIndent;
  for (const child of target.node.children) {
    if (child.type === "JSXText" || child.start == null) continue;
    const lineStart = source.lastIndexOf("\n", Math.max(0, child.start - 1)) + 1;
    if (source.slice(lineStart, child.start).trim() !== "") continue;
    const indent = lineIndent(source, child.start);
    if (indent.length > targetIndent.length) return indent;
  }
  const parentIsJsx = target.parent.type === "JSXElement" || target.parent.type === "JSXFragment";
  const parentIndent = parentIsJsx && target.parent.start != null ? lineIndent(source, target.parent.start) : null;
  const unit = parentIndent != null && targetIndent.startsWith(parentIndent) && targetIndent.length > parentIndent.length
    ? targetIndent.slice(parentIndent.length)
    : "  ";
  return targetIndent + unit;
}

function place(source: string, target: Hit, position: MovePosition, raw: string, sourceIndent: string): Patch | Failure {
  const node = target.node;
  if (node.start == null || node.end == null) return "not-found";
  const dest = destinationIndent(source, target, position);
  const body = reindent(raw, sourceIndent, dest);
  if (position === "before") return { start: node.start, end: node.start, text: `${body}\n${dest}` };
  if (position === "after") return { start: node.end, end: node.end, text: `\n${dest}${body}` };
  if (node.openingElement.selfClosing || !node.closingElement) return "not-literal";
  const box = bounds(node);
  if (!box) return "not-literal";
  const contents = node.children.filter(isContent);
  if (contents.length === 0) {
    return { start: box.openEnd, end: box.closeStart, text: `\n${dest}${body}\n${lineIndent(source, box.closeStart)}` };
  }
  if (position === "inside-start") {
    const first = contents[0];
    if (!first || first.start == null) return "not-found";
    const between = source.slice(box.openEnd, first.start);
    const breakAfter = between.includes("\n") ? "" : `\n${dest}`;
    return { start: box.openEnd, end: box.openEnd, text: `\n${dest}${body}${breakAfter}` };
  }
  const last = contents[contents.length - 1];
  if (!last || last.end == null) return "not-found";
  const between = source.slice(last.end, box.closeStart);
  const breakAfter = between.includes("\n") ? "" : `\n${lineIndent(source, box.closeStart)}`;
  return { start: last.end, end: last.end, text: `\n${dest}${body}${breakAfter}` };
}

function childIndex(kids: t.Node[], node: t.JSXElement): number {
  return kids.findIndex((child) => child === node || (child.type === node.type && child.start === node.start && child.end === node.end));
}

// `collapse` is for a removal that leaves the parent with no markup child: the
// tags stay on their own lines instead of collapsing to `<div></div>`.
function removalPatch(source: string, hit: Hit, collapse: boolean): Patch | Failure {
  if (!isLiteral(hit)) return "not-literal";
  const node = hit.node;
  const kids = childrenOf(hit.parent);
  if (!kids || node.start == null || node.end == null) return "not-found";
  const index = childIndex(kids, node);
  if (index < 0) return "not-found";
  if (hit.parent.type !== "JSXElement" && hit.parent.type !== "JSXFragment") return "not-literal";
  const contents = kids.filter(isContent);
  if (collapse && contents.length === 1) {
    const box = bounds(hit.parent);
    if (!box) return "not-literal";
    return { start: box.openEnd, end: box.closeStart, text: `\n${lineIndent(source, box.closeStart)}` };
  }
  const prev = kids[index - 1];
  const next = kids[index + 1];
  const hasPrev = kids.slice(0, index).some(isContent);
  if (hasPrev && isBlankText(prev) && prev.value.includes("\n") && prev.start != null) {
    return { start: prev.start, end: node.end, text: "" };
  }
  if (!hasPrev && isBlankText(next) && next.value.includes("\n") && next.end != null) {
    return { start: node.start, end: next.end, text: "" };
  }
  return { start: node.start, end: node.end, text: "" };
}

function stays(sourceHit: Hit, targetHit: Hit, position: MovePosition): boolean {
  if (position === "before" || position === "after") return targetHit.parent === sourceHit.parent;
  return targetHit.node === sourceHit.parent;
}

function applyPatches(source: string, patches: Patch[]): string | null {
  const ordered = [...patches].sort((a, b) => a.start - b.start || a.end - b.end);
  let out = "";
  let cursor = 0;
  for (const patch of ordered) {
    if (patch.start < cursor || patch.end < patch.start || patch.end > source.length) return null;
    out += source.slice(cursor, patch.start) + patch.text;
    cursor = patch.end;
  }
  return out + source.slice(cursor);
}

export function removeElement(source: string, range: ElementRange): string | Failure {
  const ast = parse(source);
  if (!ast) return "not-found";
  const hit = find(ast, range);
  if (!hit) return "not-found";
  const patch = removalPatch(source, hit, true);
  if (typeof patch === "string") return patch;
  return applyPatches(source, [patch]) ?? "not-found";
}

export function moveElement(source: string, from: ElementRange, to: ElementRange, position: MovePosition): string | Failure {
  const ast = parse(source);
  if (!ast) return "not-found";
  const sourceHit = find(ast, from);
  const targetHit = find(ast, to);
  if (!sourceHit || !targetHit || sourceHit.node.start == null || sourceHit.node.end == null) return "not-found";
  if (!isLiteral(sourceHit)) return "not-literal";
  if ((position === "before" || position === "after") && !isLiteral(targetHit)) return "not-literal";
  // The target sits inside the moved element: into itself or its own descendant.
  if (from.start < to.end && to.start < from.end) return "not-literal";
  const placed = place(source, targetHit, position, source.slice(sourceHit.node.start, sourceHit.node.end), lineIndent(source, sourceHit.node.start));
  if (typeof placed === "string") return placed;
  const removed = removalPatch(source, sourceHit, !stays(sourceHit, targetHit, position));
  if (typeof removed === "string") return removed;
  return applyPatches(source, [removed, placed]) ?? "not-literal";
}

export function insertElement(source: string, at: ElementRange, snippet: string, position: InsertPosition): string | Failure {
  const ast = parse(source);
  if (!ast) return "not-found";
  const hit = find(ast, at);
  if (!hit) return "not-found";
  if (position === "after" && !isLiteral(hit)) return "not-literal";
  const placed = place(source, hit, position, snippet, "");
  if (typeof placed === "string") return placed;
  return applyPatches(source, [placed]) ?? "not-found";
}
