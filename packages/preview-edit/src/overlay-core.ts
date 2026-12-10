export const COMPUTED_KEYS = [
  "fontFamily", "fontSize", "fontWeight", "color", "backgroundColor",
  "width", "height", "padding", "gap", "borderRadius", "display",
] as const;
export type Computed = Record<(typeof COMPUTED_KEYS)[number], string>;

// The web panel accepts these caps (computedSchema in live/live-messages.ts).
const CAPS: Record<(typeof COMPUTED_KEYS)[number], number> = {
  fontFamily: 120, fontSize: 12, fontWeight: 12, color: 40, backgroundColor: 40,
  width: 12, height: 12, padding: 12, gap: 12, borderRadius: 12, display: 20,
};
const SKIPPED = new Set(["HTML", "BODY", "HEAD", "SCRIPT", "STYLE", "LINK", "META", "NOSCRIPT"]);

export function isPickable(el: Element): boolean {
  return el.nodeType === 1 && !SKIPPED.has(el.tagName);
}

// A shorthand such as "4px 8px 4px 8px" is shown as its first value.
const first = (value: string) => value.trim().split(/\s+/)[0] ?? "";

export function readComputed(el: Element, win: Window): Computed {
  const style = win.getComputedStyle(el);
  const raw: Record<(typeof COMPUTED_KEYS)[number], string> = {
    fontFamily: style.fontFamily, fontSize: style.fontSize, fontWeight: style.fontWeight,
    color: style.color, backgroundColor: style.backgroundColor, width: style.width, height: style.height,
    padding: first(style.padding), gap: first(style.gap), borderRadius: first(style.borderRadius), display: style.display,
  };
  const out = {} as Computed;
  for (const key of COMPUTED_KEYS) out[key] = raw[key].slice(0, CAPS[key]);
  return out;
}

export function describeElement(el: Element, win: Window) {
  return {
    tag: el.tagName.toLowerCase(),
    text: (el.textContent ?? "").trim().slice(0, 200),
    html: el.outerHTML.slice(0, 600),
    computed: readComputed(el, win),
  };
}

export function pathTo(el: Element, root: Element): number[] {
  const path: number[] = [];
  for (let node: Element | null = el; node && node !== root; node = node.parentElement) {
    const parent: Element | null = node.parentElement;
    if (!parent) return [];
    path.unshift(Array.prototype.indexOf.call(parent.children, node));
  }
  return path;
}

export function elementAt(root: Element, path: readonly number[]): Element | null {
  let node: Element | undefined = root;
  for (const index of path) {
    node = node?.children[index];
    if (!node) return null;
  }
  return node ?? null;
}

// Editing text in place is only offered for text-only elements: restoring or reporting
// textContent on an element with child elements would flatten or lose them.
export function canEditText(el: Element): boolean {
  return el.children.length === 0;
}

export type HandleKind = "right" | "bottom" | "corner";
export type Size = { width: number; height: number };

// Only the dimensions the handle can change AND that really changed are reported, so a plain
// click on a handle never writes the current size into the user's code.
export function changedSize(kind: HandleKind, start: Size, end: Size): { width?: number; height?: number } | null {
  const out: { width?: number; height?: number } = {};
  if (kind !== "bottom" && end.width !== start.width) out.width = end.width;
  if (kind !== "right" && end.height !== start.height) out.height = end.height;
  return Object.keys(out).length ? out : null;
}

export type TreeNode = { path: number[]; depth: number; tag: string; label: string; children: number };

// The first level under the root is depth 0. Deeper than this is left out of the list.
const MAX_TREE_DEPTH = 14;

function isOrionNode(el: Element): boolean {
  return el.id.startsWith("orion-") || el.tagName.toLowerCase().startsWith("orion-");
}

// isPickable already rejects the document shell, script, style, link, meta and noscript.
function isListed(el: Element): boolean {
  return isPickable(el) && el.tagName.toLowerCase() !== "template" && !isOrionNode(el);
}

function ownText(el: Element): string {
  let text = "";
  const nodes = el.childNodes;
  for (let index = 0; index < nodes.length; index += 1) {
    const node = nodes[index];
    if (node?.nodeType === 3) text += node.textContent ?? "";
  }
  return text;
}

// First match wins: aria-label, the element's own text, #id, the first class, or empty.
function labelOf(el: Element): string {
  const aria = el.getAttribute("aria-label")?.trim() ?? "";
  if (aria) return aria;
  const text = ownText(el).trim().slice(0, 40);
  if (text) return text;
  if (el.id) return `#${el.id}`;
  return el.classList.item(0) ?? "";
}

function listedChildCount(el: Element): number {
  let count = 0;
  const children = el.children;
  for (let index = 0; index < children.length; index += 1) {
    const child = children[index];
    if (child && isListed(child)) count += 1;
  }
  return count;
}

export type ElementIn = { path: number[]; tag: string; label: string; coverage: number };

function overlapArea(
  a: { x: number; y: number; width: number; height: number },
  b: { x: number; y: number; width: number; height: number },
): number {
  const width = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x);
  const height = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y);
  return width > 0 && height > 0 ? width * height : 0;
}

// Pickable elements whose box overlaps `rect`. An element counts when the overlap is at least
// half of that element's own area. `coverage` is the overlap divided by the rect's area.
// Smallest sufficient element first, at most `limit`.
export function elementsIn(
  root: Element,
  win: Window,
  rect: { x: number; y: number; width: number; height: number },
  limit = 5,
): ElementIn[] {
  if (root.ownerDocument !== win.document || !Number.isFinite(limit) || limit <= 0) return [];
  if (!Number.isFinite(rect.x) || !Number.isFinite(rect.y) || !(rect.width > 0) || !(rect.height > 0)) return [];
  const rectArea = rect.width * rect.height;
  const found: { el: Element; area: number; coverage: number }[] = [];
  const consider = (el: Element) => {
    if (!isPickable(el)) return;
    const box = el.getBoundingClientRect();
    if (!(box.width > 0) || !(box.height > 0)) return;
    const overlap = overlapArea(box, rect);
    const area = box.width * box.height;
    if (overlap < area * 0.5) return;
    found.push({ el, area, coverage: overlap / rectArea });
  };
  consider(root);
  const all = root.querySelectorAll("*");
  for (let index = 0; index < all.length; index += 1) {
    const el = all[index];
    if (el) consider(el);
  }
  found.sort((a, b) => a.area - b.area || b.coverage - a.coverage);
  return found.slice(0, Math.floor(limit)).map(({ el, coverage }) => ({
    path: pathTo(el, root),
    tag: el.tagName.toLowerCase(),
    label: labelOf(el),
    coverage,
  }));
}

// Depth-first over the root's descendants. `path` is the child-index path `elementAt` walks,
// so the root itself is the origin and is not a row.
export function pageTree(root: Element, win: Window, limit = 800): TreeNode[] {
  if (limit <= 0 || root.ownerDocument !== win.document) return [];
  const nodes: TreeNode[] = [];
  const visit = (parent: Element, parentPath: number[], depth: number) => {
    if (depth > MAX_TREE_DEPTH) return;
    const children = parent.children;
    for (let index = 0; index < children.length; index += 1) {
      if (nodes.length >= limit) return;
      const child = children[index];
      if (!child || !isListed(child)) continue;
      const path = parentPath.concat(index);
      nodes.push({
        path,
        depth,
        tag: child.tagName.toLowerCase(),
        label: labelOf(child),
        children: listedChildCount(child),
      });
      visit(child, path, depth + 1);
    }
  };
  visit(root, [], 0);
  return nodes;
}
