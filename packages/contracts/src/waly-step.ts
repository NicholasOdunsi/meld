import { z } from "zod";
import { planKeepsItsPromises, WalyRequestTypeSchema, WalyVariationCountSchema } from "./waly-request";

/** Tools Waly may plan. The connector stays tool-less; Orion runs these. */
export const WALY_STEP_TOOLS = [
  "open",
  "close",
  "focus",
  "read_doc",
  "write_doc",
  "edit_doc",
  "design_flow",
  "create_screen",
  "variations",
  "edit_screen",
  "make_board",
  "draw",
  "edit_element",
  "show_site",
  "ask",
  "say",
] as const;

export type WalyStepTool = (typeof WALY_STEP_TOOLS)[number];

const id = z.string().trim().min(1).max(200);
const key = z.string().trim().min(1).max(80);
const brief = z.string().trim().min(1).max(1_000);
const title = z.string().trim().min(1).max(120).nullable();
const pane = z.enum(["docs", "canvas", "browser"]);

const editKindsNeedingValue = new Set([
  "text",
  "color",
  "backgroundColor",
  "fontSize",
  "addClasses",
  "removeClasses",
]);

const WalyStepEditSchema = z.object({
  kind: z.enum([
    "remove",
    "insert",
    "move",
    "text",
    "color",
    "backgroundColor",
    "fontSize",
    "addClasses",
    "removeClasses",
  ]),
  value: z.string().max(200).nullable(),
  snippet: z.enum(["text", "box", "image", "button"]).nullable(),
  position: z.enum(["before", "after", "inside-start", "inside-end"]).nullable(),
}).strict();

export type WalyStepEdit = z.infer<typeof WalyStepEditSchema>;

function editIsComplete(edit: WalyStepEdit): boolean {
  if (edit.kind === "move") return edit.position != null;
  if (edit.kind === "insert") return edit.snippet != null;
  if (editKindsNeedingValue.has(edit.kind)) return edit.value != null && edit.value.length > 0;
  return true;
}

export const WalyStepSchema = z.discriminatedUnion("tool", [
  z.object({ tool: z.literal("open"), pane }).strict(),
  z.object({ tool: z.literal("close"), pane }).strict(),
  z.object({
    tool: z.literal("focus"),
    target: z.enum(["doc", "screen", "flow"]),
    id,
  }).strict(),
  z.object({ tool: z.literal("read_doc"), id }).strict(),
  z.object({ tool: z.literal("write_doc"), brief, title }).strict(),
  z.object({ tool: z.literal("edit_doc"), id, brief }).strict(),
  z.object({
    tool: z.literal("design_flow"),
    brief,
    title,
    docIds: z.array(id).max(8),
    reuseKeys: z.array(key).max(12),
    endOn: key.nullable(),
  }).strict(),
  z.object({ tool: z.literal("create_screen"), brief, title }).strict(),
  z.object({
    tool: z.literal("variations"),
    id,
    brief,
    count: WalyVariationCountSchema,
  }).strict(),
  z.object({ tool: z.literal("edit_screen"), id, brief }).strict(),
  z.object({ tool: z.literal("make_board"), brief, title }).strict(),
  z.object({ tool: z.literal("draw"), brief }).strict(),
  z.object({ tool: z.literal("edit_element"), edit: WalyStepEditSchema }).strict(),
  z.object({ tool: z.literal("show_site") }).strict(),
  z.object({
    tool: z.literal("ask"),
    question: z.string().trim().min(1).max(200),
    answers: z.array(z.string().trim().min(1).max(80)).max(3),
  }).strict(),
  z.object({ tool: z.literal("say"), text: z.string().trim().min(1).max(200) }).strict(),
]);

export type WalyStep = z.infer<typeof WalyStepSchema>;

export const WalyStepResultSchema = z.object({
  say: z.string().trim().min(1).max(200).nullable(),
  steps: z.array(WalyStepSchema).max(12),
  done: z.boolean(),
  requestType: WalyRequestTypeSchema.optional(),
}).strict().refine((result) => result.steps.every((step) => (
  step.tool !== "edit_element" || editIsComplete(step.edit)
)), "edit is missing a field its kind needs. move needs position, insert needs snippet, and text, color, backgroundColor, fontSize, addClasses, and removeClasses need value.")
  .refine((result) => !result.requestType || planKeepsItsPromises(result.requestType, result.steps),
    "a document builds screens only beside a doc step, an answer changes nothing, and a screen that gets options is not edited");

export type WalyStepResult = z.infer<typeof WalyStepResultSchema>;

/** Tool names in order. A live eval treats `expected` as a subsequence of these. */
export function walyStepToolNames(result: WalyStepResult): string[] {
  return result.steps.map((step) => step.tool);
}

export function walyStepPlanMatches(actual: readonly string[], expected: readonly string[]): boolean {
  let index = 0;
  for (const tool of actual) {
    if (index < expected.length && tool === expected[index]) index += 1;
  }
  return index === expected.length;
}
