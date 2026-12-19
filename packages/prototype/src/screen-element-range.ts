import { parse, parseFragment, serializeOuter, type DefaultTreeAdapterTypes } from "parse5";

type Element = DefaultTreeAdapterTypes.Element;

function children(node: DefaultTreeAdapterTypes.ParentNode): Element[] {
  return node.childNodes.filter((child): child is Element => "tagName" in child);
}

/**
 * Match WebKit outerHTML to authored HTML without relying on identical quoting,
 * entity spelling, implicit elements or letter case. Legacy screen fragments
 * live inside a generated shell, so a body path alone is never sufficient.
 */
export function screenElementRange(
  source: string,
  snippet: string,
  path: readonly number[],
  fragment: boolean,
): { start: number; end: number } | null {
  if (!snippet.trim()) return null;
  const root = fragment
    ? parseFragment(source, { sourceCodeLocationInfo: true })
    : children(parse(source, { sourceCodeLocationInfo: true }))
        .flatMap(children).find(el => el.tagName === "body");
  if (!root) return null;
  const candidates = children(root);
  const matches: Element[] = [];
  const normalized = children(parseFragment(snippet))[0];
  if (!normalized) return null;
  const expected = serializeOuter(normalized);
  const truncated = snippet.length >= 768; // WalyCapture caps outerHTML at 768 UTF-16 units.
  while (candidates.length) {
    const el = candidates.pop()!;
    candidates.push(...children(el));
    const loc = el.sourceCodeLocation;
    if (!loc || el.tagName !== normalized.tagName) continue;
    const raw = source.slice(loc.startOffset, loc.endOffset);
    const serialized = serializeOuter(el);
    if (raw === snippet || serialized === expected ||
        (truncated && (raw.startsWith(snippet) || serialized.startsWith(snippet)))) {
      matches.push(el);
    }
  }
  let selected = matches.length === 1 ? matches[0] : undefined;
  if (!fragment && matches.length > 1) {
    let node: DefaultTreeAdapterTypes.ParentNode | undefined = root;
    for (const index of path) node = node && children(node)[index];
    selected = matches.find(el => el === node);
  }
  const loc = selected?.sourceCodeLocation;
  return loc ? { start: loc.startOffset, end: loc.endOffset } : null;
}
