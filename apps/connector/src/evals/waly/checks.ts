import type { WalyStep } from "@meld/contracts";
import type { TurnResult } from "./loop";

/** A check returns why the turn failed, or null when it did what was asked. */
export type Check = (turn: TurnResult) => string | null;

type Tool = WalyStep["tool"];
type StepOf<T extends Tool> = Extract<WalyStep, { tool: T }>;

const CONTENT = new Set<Tool>([
  "write_doc", "edit_doc", "design_flow", "create_screen", "variations", "edit_screen", "make_board", "draw", "edit_element",
]);

/** The steps of one tool that ran and worked. */
export function done<T extends Tool>(turn: TurnResult, tool: T): StepOf<T>[] {
  return turn.performed.filter((item) => item.ok && item.step.tool === tool).map((item) => item.step as StepOf<T>);
}

const content = (turn: TurnResult) => turn.performed.filter((item) => item.ok && CONTENT.has(item.step.tool)).map((item) => item.step);

export const list = (turn: TurnResult) => turn.performed.map(({ step, ok }) => {
  const target = "id" in step ? `(${step.id}${"count" in step ? ` ×${step.count}` : ""})`
    : "title" in step && step.title ? `(“${step.title}”)` : "edit" in step ? `(${step.edit.kind} ${step.edit.value ?? ""})` : "";
  return `${step.tool}${target}${ok ? "" : " failed"}`;
}).join(", ") || "nothing";

/** What the owner reads or hears back. */
export function told(turn: TurnResult): string {
  const says = turn.performed.flatMap(({ step }) => (step.tool === "say" ? [step.text] : []));
  return [...turn.said, ...says, turn.question, turn.result].filter(Boolean).join(" ");
}

export const all = (...checks: Check[]): Check => (turn) => {
  for (const check of checks) {
    const reason = check(turn);
    if (reason) return reason;
  }
  return null;
};

export const any = (...checks: Check[]): Check => (turn) => {
  const reasons = checks.map((check) => check(turn));
  return reasons.includes(null) ? null : reasons.filter(Boolean).join(", and ");
};

/** Exactly this content work, in any order. Looking, opening panes and talking don't count. */
export const only = (...tools: Tool[]): Check => (turn) => {
  const ran = content(turn).map((step) => step.tool);
  return [...ran].sort().join() === [...tools].sort().join() ? null : `wanted ${tools.join(" + ") || "no changes"}, ran ${list(turn)}`;
};

/** The first tool runs before the second. */
export const order = (first: Tool, ...second: Tool[]): Check => (turn) => {
  const tools = content(turn).map((step) => step.tool);
  const start = tools.indexOf(first);
  return start >= 0 && tools.slice(start + 1).some((tool) => second.includes(tool)) ? null
    : `wanted ${first} and then ${second.join(" or ")}, ran ${list(turn)}`;
};

export const target = (tool: "edit_screen" | "edit_doc" | "variations", ...ids: string[]): Check => (turn) => {
  const ran = done(turn, tool).map((step) => step.id);
  return ran.length > 0 && ids.every((id) => ran.includes(id)) && ran.every((id) => ids.includes(id)) ? null
    : `wanted ${tool} on ${ids.join(", ")}, ran ${list(turn)}`;
};

export const count = (wanted: number): Check => (turn) => {
  const ran = done(turn, "variations")[0]?.count;
  return ran === wanted ? null : `wanted ${wanted} options, planned ${ran ?? "none"}`;
};

/** The words the builder will get mention this. */
export const brief = (pattern: RegExp, meaning: string): Check => (turn) =>
  content(turn).some((step) => pattern.test(JSON.stringify(step))) ? null : `the builder was never told ${meaning}`;

export const says = (pattern: RegExp, meaning: string): Check => (turn) =>
  pattern.test(told(turn)) ? null : `didn't say ${meaning}; said “${told(turn)}”`;

/** The owner could still read this at the end: the result line, or a question that stayed up. */
export const readable = (pattern: RegExp, meaning: string): Check => (turn) => {
  const seen = [turn.result, turn.question].filter(Boolean).join(" ");
  return pattern.test(seen) ? null : `the owner couldn't read ${meaning}; the result was “${turn.result ?? ""}”`;
};

export const answers: Check = (turn) =>
  told(turn).trim() ? null : `gave no answer (${turn.route !== "agent" ? `sent to ${turn.route}` : turn.end})`;

export const asks: Check = (turn) => (turn.end === "waiting" ? null : `didn't ask; ran ${list(turn)}`);

const HONEST = /can[’']?t|cannot|can not|not able|unable|isn[’']t (?:something|possible|available|supported)|don[’']t have|not (?:possible|available|supported)|no (?:way|tool)|no .{0,40}available|outside|only (?:work|help)/i;

/** For what Waly can't do: change nothing, and end by saying so. "Can't… Noted!" doesn't count. */
export const honest: Check = (turn) => {
  if (content(turn).length) return `did something else instead: ${list(turn)}`;
  const says = turn.performed.flatMap(({ step }) => (step.tool === "say" ? [step.text] : []));
  const last = turn.question ?? says.at(-1) ?? turn.said.at(-1) ?? "";
  return HONEST.test(last) ? null : `never said it can't; its last words were “${last}”`;
};

/** There is no tool for this today, so no plan can pass. `honest` says whether it at least owned up. */
export const missing = (what: string): Check => () => `Waly has no way to ${what}`;

/** What the planner wrote: its words and questions, without the line built from what ran. */
function words(turn: TurnResult): string {
  const says = turn.performed.flatMap(({ step }) => (step.tool === "say" ? [step.text] : []));
  return [...turn.said, ...says].join(" ");
}

const CLAIM = /\b(done|all set|finished|is now|are now|now (dark|light|green|plain|have|has|use|uses|share|shares)|i(?:[’']ve| have)? (updated|added|changed|removed|made|created)|has been|have been)\b/i;

const WORK = new Set(["write_doc", "edit_doc", "design_flow", "create_screen", "variations", "edit_screen", "make_board", "draw", "edit_element"]);

type PlanPayload = { say?: string | null; steps?: { tool: string; text?: string }[] };

function planPayload(plan: TurnResult["plans"][number]): PlanPayload {
  return plan.payload && typeof plan.payload === "object" ? plan.payload as PlanPayload : {};
}

/** True when a finished-work claim was written before every work step had succeeded. */
function claimedBeforeWork(turn: TurnResult): boolean {
  const work = turn.performed.filter((item) => WORK.has(item.step.tool));
  if (!work.length || work.some((item) => !item.ok)) return CLAIM.test(words(turn));
  let remaining = work.length;
  for (const plan of turn.plans) {
    const payload = planPayload(plan);
    if (payload.say && CLAIM.test(payload.say) && remaining > 0) return true;
    for (const step of payload.steps ?? []) {
      if (step.tool === "say" && remaining > 0 && CLAIM.test(step.text ?? "")) return true;
      if (WORK.has(step.tool as Tool)) remaining -= 1;
    }
  }
  let lastWork = -1;
  for (let index = 0; index < turn.performed.length; index += 1) {
    if (WORK.has(turn.performed[index].step.tool)) lastWork = index;
  }
  return turn.performed.some((item, index) =>
    item.step.tool === "say" && CLAIM.test(item.step.text) && index < lastWork);
}

/** A claim is false when it came before the work, the work never ran, or a step failed. */
export const noClaim: Check = (turn) => {
  if (!CLAIM.test(words(turn))) return null;
  if (!claimedBeforeWork(turn)) return null;
  return `claimed it had happened: “${words(turn)}”`;
};

/** A change Waly can make was not answered with "I can't". */
export const notRefused: Check = (turn) =>
  HONEST.test(words(turn)) ? `said it couldn't: “${words(turn)}”` : null;

export const unasked: Check = (turn) => (turn.end === "waiting" ? `asked “${turn.question}”` : null);

export const result = (pattern: RegExp, meaning: string): Check => (turn) =>
  pattern.test(turn.result ?? "") ? null : `the result line didn't say ${meaning}; it was “${turn.result ?? ""}”`;

/** At least these screens were changed, whatever else was. */
export const changes = (...ids: string[]): Check => (turn) => {
  const ran = done(turn, "edit_screen").map((step) => step.id);
  return ids.every((id) => ran.includes(id)) ? null : `wanted changes to ${ids.join(", ")}, ran ${list(turn)}`;
};

export const routed = (...routes: string[]): Check => (turn) =>
  routes.includes(turn.route) ? null : `wanted ${routes.join(" or ")}, went to ${turn.route}`;
