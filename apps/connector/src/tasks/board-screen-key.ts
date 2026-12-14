import type { DesignScreenBatch, DesignScreenPayload } from "@meld/prototype";

/** Boards are design screens whose key starts with this. The planner must not treat them as app screens. */
export const BOARD_SCREEN_KEY_PREFIX = "board-";

const KEY = /^[a-z][a-z0-9_-]{0,63}$/;

/** The single-screen board generator always starts its instruction with this sentence. */
export function isBoardGenerationInstruction(instruction: string): boolean {
  return instruction.includes("Make ONE wide board");
}

function uniqueKey(base: string, used: Set<string>): string {
  let candidate = base.slice(0, 64);
  if (!KEY.test(candidate)) candidate = "board";
  if (!used.has(candidate)) return candidate;
  for (let n = 2; n < 1_000; n += 1) {
    const suffix = `-${n}`;
    const next = `${candidate.slice(0, 64 - suffix.length)}${suffix}`;
    if (!used.has(next) && KEY.test(next)) return next;
  }
  return candidate;
}

function boardKey(key: string | undefined, used: Set<string>): string {
  const base = !key
    ? "board"
    : key.startsWith(BOARD_SCREEN_KEY_PREFIX)
      ? key
      : `${BOARD_SCREEN_KEY_PREFIX}${key}`;
  const next = uniqueKey(base, used);
  used.add(next);
  return next;
}

function retarget(key: string | null | undefined, renames: ReadonlyMap<string, string>): string | null | undefined {
  if (!key) return key;
  return renames.get(key) ?? key;
}

function retargetLayout(
  layout: DesignScreenPayload["layout"],
  renames: ReadonlyMap<string, string>,
): DesignScreenPayload["layout"] {
  if (!layout?.create) return layout;
  return {
    ...layout,
    create: {
      ...layout.create,
      actions: layout.create.actions.map((action) => ({
        ...action,
        targetScreenKey: retarget(action.targetScreenKey, renames),
      })),
    },
  };
}

/** Forces every screen in a board generation to a `board-` key, and retargets links that used the old key. */
export function withBoardScreenKeys(batch: DesignScreenBatch): DesignScreenBatch {
  const used = new Set<string>();
  const renames = new Map<string, string>();
  const screens = batch.screens.map((screen) => {
    const next = boardKey(screen.screenKey, used);
    if (screen.screenKey && screen.screenKey !== next) renames.set(screen.screenKey, next);
    return { ...screen, screenKey: next };
  });
  if (renames.size === 0) return { screens };
  return {
    screens: screens.map((screen) => ({
      ...screen,
      actions: screen.actions.map((action) => ({
        ...action,
        targetScreenKey: retarget(action.targetScreenKey, renames),
      })),
      layout: retargetLayout(screen.layout, renames),
    })),
  };
}
