// The links a screen's buttons make to other screens, as the Mac stream reads
// them. Pure: the feed reads the rows, this decides which links count.

export type ScreenLink = { label: string; targetKey: string };

export const SCREEN_LINKS_MAX = 40;
export const SCREEN_LINK_LABEL_MAX = 80;
const SCREEN_KEY = /^[a-z][a-z0-9_-]{0,63}$/;

export type LinkAction = { label: string; targetScreenKey?: string | null };

export type ScreenLinkInput = {
  sourceKind: "legacy" | "html" | "react";
  // The version's own actions (legacy screens).
  actions: readonly LinkAction[];
  // The shared layout's actions, when the screen sits in one (legacy screens).
  layoutActions: readonly LinkAction[];
  // design_screen_versions.links (html and react screens).
  links: readonly string[];
  // Each screen key in the room to its screen's name.
  nameByKey: ReadonlyMap<string, string>;
};

export function screenLinks(input: ScreenLinkInput): ScreenLink[] {
  const out: ScreenLink[] = [];
  const seen = new Set<string>();
  const add = (label: string, targetKey: string) => {
    const trimmed = label.trim().slice(0, SCREEN_LINK_LABEL_MAX).trim();
    if (!trimmed || !SCREEN_KEY.test(targetKey) || out.length >= SCREEN_LINKS_MAX) return;
    const id = `${targetKey}\u0000${trimmed}`;
    if (seen.has(id)) return;
    seen.add(id);
    out.push({ label: trimmed, targetKey });
  };
  if (input.sourceKind === "legacy") {
    for (const action of [...input.actions, ...input.layoutActions]) {
      if (action.targetScreenKey) add(action.label, action.targetScreenKey);
    }
  } else {
    for (const key of input.links) add(input.nameByKey.get(key)?.trim() || key, key);
  }
  return out;
}
