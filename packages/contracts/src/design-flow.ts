import { z } from "zod";

/** A flow has at most this many screens: what one design_screen_generate batch can build. */
export const DESIGN_FLOW_MAX_SCREENS = 12;
export const DESIGN_FLOW_MAX_LINKS = 40;
export const DESIGN_FLOW_PURPOSE_MAX = 300;
export const DESIGN_FLOW_LABEL_MAX = 80;

/** The same slug as design_screens.screen_key. */
export const FlowScreenKeySchema = z.string().regex(/^[a-z][a-z0-9_-]{0,63}$/);

export type FlowPlanShape = {
  screens: readonly { key: string; role: "main" | "side"; from: string | null }[];
  links: readonly { from: string; to: string; label?: string }[];
};

/** A main-path button that is allowed to point at an earlier main screen. */
const BACK_OR_EDIT = /\b(back|edit|change)\b/i;

/**
 * Indexes of links from a main screen to an earlier main screen, unless the
 * label is a back, edit, or change action. The reason strings name the index
 * only, never the model's label.
 */
export function backwardMainLinkIndexes(plan: FlowPlanShape): number[] {
  const mainIndex = new Map<string, number>();
  for (const screen of plan.screens) {
    if (screen.role === "main" && !mainIndex.has(screen.key)) mainIndex.set(screen.key, mainIndex.size);
  }
  const indexes: number[] = [];
  plan.links.forEach((link, index) => {
    const from = mainIndex.get(link.from);
    const to = mainIndex.get(link.to);
    if (from === undefined || to === undefined || to >= from) return;
    if (link.label !== undefined && BACK_OR_EDIT.test(link.label)) return;
    indexes.push(index);
  });
  return indexes;
}

/** Drops main-path links that move backward. A Back, Edit, or Change label stays. */
export function omitBackwardMainLinks<T extends FlowPlanShape>(plan: T): T {
  const drop = new Set(backwardMainLinkIndexes(plan));
  if (drop.size === 0) return plan;
  return { ...plan, links: plan.links.filter((_, index) => !drop.has(index)) };
}

/**
 * The plan rules from the spec (2b). Returns Meld's own descriptions (indexes,
 * never model text), so they are safe to log. Empty means valid.
 *
 * `existingKeys` are screens another flow already owns. Those may only be this
 * flow's first main screen (where it starts) or its last main screen (where it
 * ends). A middle step has to be a new screen.
 */
export function flowPlanProblems(plan: FlowPlanShape, existingKeys?: ReadonlySet<string>): string[] {
  const problems: string[] = [];
  const byKey = new Map(plan.screens.map((screen) => [screen.key, screen]));
  if (plan.screens.length < 1 || plan.screens.length > DESIGN_FLOW_MAX_SCREENS) problems.push("screen count");
  if (byKey.size !== plan.screens.length) problems.push("duplicate key");
  if (!plan.screens.some((screen) => screen.role === "main")) problems.push("no main screen");
  plan.screens.forEach((screen, index) => {
    if (screen.role === "main") {
      if (screen.from !== null) problems.push(`screens.${index}.from set on a main screen`);
      return;
    }
    if (screen.from === null || screen.from === screen.key || !byKey.has(screen.from)) {
      problems.push(`screens.${index}.from missing`);
      return;
    }
    // A side screen must reach the main path by following `from`.
    let current = byKey.get(screen.from);
    for (let steps = 0; current && current.role === "side" && steps <= DESIGN_FLOW_MAX_SCREENS; steps += 1) {
      current = current.from === null ? undefined : byKey.get(current.from);
    }
    if (!current || current.role !== "main") problems.push(`screens.${index} never reaches the main path`);
  });
  plan.links.forEach((link, index) => {
    if (!byKey.has(link.from) || !byKey.has(link.to)) problems.push(`links.${index} endpoint missing`);
  });
  for (const index of backwardMainLinkIndexes(plan)) {
    problems.push(`links.${index} moves backward on the main path`);
  }
  if (existingKeys && existingKeys.size > 0) {
    const main = plan.screens.filter((screen) => screen.role === "main");
    const ends = new Set<string>();
    const first = main[0]?.key;
    const last = main[main.length - 1]?.key;
    if (first) ends.add(first);
    if (last) ends.add(last);
    plan.screens.forEach((screen, index) => {
      if (!existingKeys.has(screen.key) || ends.has(screen.key)) return;
      problems.push(`screens.${index} reuses an existing screen`);
    });
  }
  return problems;
}

const PlannedScreenSchema = z.object({
  key: FlowScreenKeySchema,
  name: z.string().trim().min(1).max(120),
  role: z.enum(["main", "side"]),
  from: FlowScreenKeySchema.nullable(),
  purpose: z.string().trim().max(DESIGN_FLOW_PURPOSE_MAX),
}).strict();

const PlannedLinkSchema = z.object({
  from: FlowScreenKeySchema,
  to: FlowScreenKeySchema,
  label: z.string().trim().min(1).max(DESIGN_FLOW_LABEL_MAX),
}).strict();

/** What a design_flow_plan task returns. Main screens come first, in path order. */
export const DesignFlowPlanResultSchema = z.object({
  flowName: z.string().trim().min(1).max(120),
  screens: z.array(PlannedScreenSchema).min(1).max(DESIGN_FLOW_MAX_SCREENS),
  links: z.array(PlannedLinkSchema).max(DESIGN_FLOW_MAX_LINKS),
}).strict().superRefine((plan, context) => {
  for (const problem of flowPlanProblems(plan)) {
    // A backward main-path link is dropped below, so the rest of the plan can still build.
    if (problem.endsWith("moves backward on the main path")) continue;
    context.addIssue({ code: "custom", path: ["screens"], message: problem });
  }
}).transform((plan) => omitBackwardMainLinks(plan));
export type DesignFlowPlanResult = z.infer<typeof DesignFlowPlanResultSchema>;

/**
 * design_flows.plan: the contract's FlowPlan. Design keys are screen keys;
 * site keys are routes like "/products/[id]", so keys allow 200 characters.
 */
export const StoredFlowPlanSchema = z.object({
  screens: z.array(z.object({
    key: z.string().min(1).max(200),
    name: z.string().min(1).max(120),
    role: z.enum(["main", "side"]),
    from: z.string().min(1).max(200).nullable(),
    purpose: z.string().max(DESIGN_FLOW_PURPOSE_MAX).nullable(),
    samplePath: z.string().min(1).max(500).nullable(),
  }).strict()).max(DESIGN_FLOW_MAX_SCREENS),
  links: z.array(z.object({
    from: z.string().min(1).max(200),
    to: z.string().min(1).max(200),
    label: z.string().min(1).max(DESIGN_FLOW_LABEL_MAX),
  }).strict()).max(DESIGN_FLOW_MAX_LINKS),
  /**
   * Screen key of another flow's screen this flow starts on, when it does.
   * Absent on flows planned before hand-off was recorded.
   */
  entryFrom: z.string().min(1).max(200).nullable().optional(),
  /** Screen key of another flow's screen this flow ends on, when it does. */
  exitTo: z.string().min(1).max(200).nullable().optional(),
  /** Edits queued so a reused screen gains this flow's buttons. Not part of the drawing. */
  handoffs: z.array(z.object({
    screenKey: z.string().min(1).max(200),
    taskId: z.string().uuid(),
  }).strict()).max(DESIGN_FLOW_MAX_SCREENS).optional(),
}).strict();
export type StoredFlowPlan = z.infer<typeof StoredFlowPlanSchema>;

export function toStoredFlowPlan(plan: DesignFlowPlanResult): StoredFlowPlan {
  return {
    screens: plan.screens.map((screen) => ({
      key: screen.key,
      name: screen.name,
      role: screen.role,
      from: screen.from,
      purpose: screen.purpose.length > 0 ? screen.purpose : null,
      samplePath: null,
    })),
    links: plan.links.map((link) => ({ from: link.from, to: link.to, label: link.label })),
  };
}
