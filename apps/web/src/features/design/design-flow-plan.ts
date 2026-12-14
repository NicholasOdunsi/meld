import type { StoredFlowPlan } from "@meld/contracts";
import { combineInstructionWithBlocks, formatScreenGenerationContext } from "@meld/prototype";
import { z } from "zod";

/** create_ai_task accepts 20,000 characters; leave room for the database's own trim. */
export const PLAN_INSTRUCTION_MAX_CHARS = 19_000;
/** The plan reads far more of the doc than a screen call can (spec 2b). */
export const PLAN_DOC_MAX_CHARS = 12_000;
export const FLOW_PLAN_BLOCK_MAX_CHARS = 1_800;
export const FLOW_CONTEXT_BLOCK_MAX_CHARS = 400;
/** Plans with more screens build in two batches: main path, then side screens. */
export const SINGLE_BATCH_MAX_SCREENS = 6;

const KEY_MAX = 64;

export type FlowDoc = { title: string; text: string };
export type KeyedName = { key: string; name: string };

const BOARD_NAME = /\b(design system|board)\b/i;

/** A design system, mood board, or a screen the board generator keyed with `board-`. */
export function isBoardScreen(screen: { key: string; name: string }): boolean {
  if (screen.key.startsWith("board-")) return true;
  return BOARD_NAME.test(screen.name.replace(/[-_]+/g, " "));
}

export function partitionCanvasScreens(screens: readonly KeyedName[]): { screens: KeyedName[]; boards: KeyedName[] } {
  const app: KeyedName[] = [];
  const boards: KeyedName[] = [];
  for (const screen of screens) (isBoardScreen(screen) ? boards : app).push({ ...screen });
  return { screens: app, boards };
}

/** The design_flow_plan instruction: JSON the connector prompt reads. Only the doc is trimmed. */
export function buildFlowPlanInstruction(input: {
  request: string;
  projectName: string;
  doc: FlowDoc | null;
  existingScreens: readonly KeyedName[];
  boards: readonly KeyedName[];
  existingFlows: readonly string[];
}): string {
  const request = input.request.slice(0, 4_000);
  const projectName = input.projectName.trim().slice(0, 120);
  const listed = (items: readonly KeyedName[]) => items.slice(0, 60).map((item) => ({ key: item.key.slice(0, 64), name: item.name.slice(0, 60) }));
  const existingScreens = listed(input.existingScreens);
  const boards = listed(input.boards);
  const existingFlows = input.existingFlows.slice(0, 20).map((name) => name.slice(0, 120));
  const title = input.doc ? input.doc.title.slice(0, 200) : "";
  let text = input.doc ? input.doc.text.slice(0, PLAN_DOC_MAX_CHARS) : null;
  const render = () => JSON.stringify({
    request,
    projectName,
    doc: text === null ? null : { title, text },
    existingScreens,
    boards,
    existingFlows,
  });
  let json = render();
  while (json.length > PLAN_INSTRUCTION_MAX_CHARS && text) {
    text = text.slice(0, Math.max(0, text.length - (json.length - PLAN_INSTRUCTION_MAX_CHARS) - 1));
    json = render();
  }
  return json;
}

const PlanInstructionSchema = z.object({
  request: z.string(),
  doc: z.object({ title: z.string(), text: z.string() }).nullable(),
  existingScreens: z.array(z.object({ key: z.string(), name: z.string() })).optional(),
});

function readPlanInstruction(instruction: string | null): z.infer<typeof PlanInstructionSchema> | null {
  if (!instruction) return null;
  try {
    const parsed = PlanInstructionSchema.safeParse(JSON.parse(instruction));
    return parsed.success ? parsed.data : null;
  } catch {
    return null;
  }
}

/** Reads back the request and doc from a plan task's instruction. */
export function parseFlowPlanInstruction(instruction: string | null): { request: string; doc: FlowDoc | null } {
  const parsed = readPlanInstruction(instruction);
  return parsed ? { request: parsed.request, doc: parsed.doc } : { request: "", doc: null };
}

/** App screens the planner was shown, so a later build can reuse them instead of generating them again. */
export function planInstructionScreens(instruction: string | null): KeyedName[] {
  return readPlanInstruction(instruction)?.existingScreens ?? [];
}

function normalizeScreenName(name: string): string {
  return name.toLowerCase().replace(/[^a-z0-9]+/g, "");
}

/**
 * When a new screen is named exactly like an existing one, use that screen's key
 * so the flow links to it instead of building a second copy.
 */
export function adoptExistingScreens(plan: StoredFlowPlan, existing: readonly KeyedName[]): StoredFlowPlan {
  const byName = new Map<string, string>();
  for (const screen of existing) {
    const name = normalizeScreenName(screen.name);
    if (name.length >= 4 && !byName.has(name)) byName.set(name, screen.key);
  }
  const existingKeys = new Set(existing.map((screen) => screen.key));
  const claimed = new Set(plan.screens.map((screen) => screen.key).filter((key) => existingKeys.has(key)));
  const renames = new Map<string, string>();
  for (const screen of plan.screens) {
    if (existingKeys.has(screen.key)) continue;
    const match = byName.get(normalizeScreenName(screen.name));
    if (!match || claimed.has(match)) continue;
    renames.set(screen.key, match);
    claimed.add(match);
  }
  if (renames.size === 0) return plan;
  const rename = (key: string) => renames.get(key) ?? key;
  return {
    screens: plan.screens.map((screen) => ({
      ...screen,
      key: rename(screen.key),
      from: screen.from === null ? null : rename(screen.from),
    })),
    links: plan.links.map((link) => ({ ...link, from: rename(link.from), to: rename(link.to) })),
  };
}

/** Keys in the plan that name a screen the room already has. Those are not built again. */
export function reusedScreenKeys(plan: StoredFlowPlan, existing: readonly KeyedName[]): Set<string> {
  const keys = new Set(existing.map((screen) => screen.key));
  return new Set(plan.screens.map((screen) => screen.key).filter((key) => keys.has(key)));
}

/** Two flows can't share a screen key: a taken key becomes key-2, key-3, … everywhere it's used. A reused existing key stays. */
export function renameCollidingKeys(plan: StoredFlowPlan, taken: ReadonlySet<string>, reuse: ReadonlySet<string> = new Set()): StoredFlowPlan {
  const used = new Set(taken);
  const planKeys = new Set(plan.screens.map((screen) => screen.key));
  const renames = new Map<string, string>();
  for (const screen of plan.screens) {
    if (reuse.has(screen.key) || !used.has(screen.key)) {
      used.add(screen.key);
      continue;
    }
    for (let n = 2; n < 1_000; n += 1) {
      const suffix = `-${n}`;
      const candidate = `${screen.key.slice(0, KEY_MAX - suffix.length)}${suffix}`;
      if (!used.has(candidate) && !planKeys.has(candidate)) {
        renames.set(screen.key, candidate);
        used.add(candidate);
        break;
      }
    }
  }
  if (renames.size === 0) return plan;
  const rename = (key: string) => renames.get(key) ?? key;
  return {
    screens: plan.screens.map((screen) => ({
      ...screen,
      key: rename(screen.key),
      from: screen.from === null ? null : rename(screen.from),
    })),
    links: plan.links.map((link) => ({ ...link, from: rename(link.from), to: rename(link.to) })),
  };
}

/**
 * One batch up to six screens; bigger plans build the main path first, then the side screens.
 * `skip` keys already exist (reused screens) and are left out of every batch.
 */
export function splitFlowBatches(plan: StoredFlowPlan, skip: ReadonlySet<string> = new Set()): string[][] {
  const screens = plan.screens.filter((screen) => !skip.has(screen.key));
  const all = screens.map((screen) => screen.key);
  if (all.length === 0) return [];
  if (all.length <= SINGLE_BATCH_MAX_SCREENS) return [all];
  const main = screens.filter((screen) => screen.role === "main").map((screen) => screen.key);
  const side = screens.filter((screen) => screen.role === "side").map((screen) => screen.key);
  if (main.length === 0) return [side];
  return side.length > 0 ? [main, side] : [main];
}

function clip(text: string, max: number): string {
  return text.length <= max ? text : `${text.slice(0, max - 1)}…`;
}

/** The protected block: this batch's screens, the rest of the flow, and the actions that must exist. */
export function formatFlowPlanBlock(
  plan: StoredFlowPlan,
  batch: readonly string[],
  maxChars = FLOW_PLAN_BLOCK_MAX_CHARS,
): string {
  const inBatch = new Set(batch);
  const byKey = new Map(plan.screens.map((screen) => [screen.key, screen]));
  const others = plan.screens.filter((screen) => !inBatch.has(screen.key));
  const links = plan.links.filter((link) => inBatch.has(link.from));
  const render = (purposeMax: number) => {
    const lines = [
      "FLOW PLAN (follow exactly). Build exactly these screens, in this order, using each key as the screenKey and each name as the name. The first one listed must be the first screen you return:",
    ];
    for (const key of batch) {
      const screen = byKey.get(key);
      if (!screen) continue;
      const role = screen.role === "main" ? "main path" : `side screen under ${screen.from ?? "the start"}`;
      const purpose = screen.purpose && purposeMax > 0 ? `: ${clip(screen.purpose, purposeMax)}` : "";
      lines.push(`- ${screen.key} "${screen.name}" (${role})${purpose}`);
    }
    if (others.length > 0) {
      lines.push("Other screens in this flow (do not build them; link to them by key):");
      for (const screen of others) lines.push(`- ${screen.key} "${screen.name}"`);
    }
    if (links.length > 0) {
      lines.push("These actions must exist, with exactly these labels and targetScreenKeys:");
      for (const link of links) lines.push(`- on ${link.from}: "${link.label}" -> ${link.to}`);
    }
    return lines.join("\n");
  };
  for (const purposeMax of [300, 160, 80, 0]) {
    const block = render(purposeMax);
    if (block.length <= maxChars) return block;
  }
  // Too many screens or links to list in full: keep whole lines from the top.
  const kept: string[] = [];
  for (const line of render(0).split("\n")) {
    if ([...kept, line].join("\n").length > maxChars) break;
    kept.push(line);
  }
  return kept.join("\n");
}

function last<T>(items: readonly T[], count: number): T[] {
  return count === 0 ? [] : items.slice(-count);
}

/**
 * The room's other screens and layouts. The flow's own keys are already in the
 * FLOW PLAN block, so they are left out here; layouts built by an earlier batch
 * show up here for the next one.
 */
function formatFlowContextBlock(plan: StoredFlowPlan, screens: readonly KeyedName[], layouts: readonly KeyedName[]): string {
  const planKeys = new Set(plan.screens.map((screen) => screen.key));
  const outside = screens.filter((screen) => !planKeys.has(screen.key));
  for (const [screenCount, layoutCount] of [[40, 10], [20, 6], [10, 4], [0, 2], [0, 0]] as const) {
    const block = formatScreenGenerationContext({
      existingScreens: last(outside, screenCount),
      danglingTargets: [],
      existingLayouts: last(layouts, layoutCount),
    });
    if (block.length <= FLOW_CONTEXT_BLOCK_MAX_CHARS) return block;
  }
  return "";
}

/**
 * The design_screen_generate instruction for one batch: request + doc first (the
 * doc is what gets trimmed), then the FLOW PLAN block and room context, which
 * combineInstructionWithBlocks keeps whole.
 */
export function buildFlowBatchInstruction(input: {
  request: string;
  doc: FlowDoc | null;
  plan: StoredFlowPlan;
  batch: readonly string[];
  existingScreens: readonly KeyedName[];
  existingLayouts: readonly KeyedName[];
  maxChars?: number;
}): string {
  const head = input.doc
    ? `${input.request}\n\nBuild the screens from this document, “${input.doc.title}”. Use its steps, names and content:\n${input.doc.text}`
    : input.request;
  return combineInstructionWithBlocks(
    head,
    [
      formatFlowPlanBlock(input.plan, input.batch),
      formatFlowContextBlock(input.plan, input.existingScreens, input.existingLayouts),
    ],
    input.maxChars ?? 4_000,
  );
}
