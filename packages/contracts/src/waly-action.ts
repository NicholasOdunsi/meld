import { z } from "zod";
import { WalyRequestTypeSchema, WalyVariationCountSchema } from "./waly-request";

export const WalyActionSchema = z.enum([
  "site_to_canvas", "create_screen", "create_flow", "variations", "board", "edit_screen", "write_doc", "edit_doc", "draw", "edit_element", "answer",
]);

const WalyElementEditSchema = z.object({
  kind: z.enum(["remove", "insert", "move", "text", "color", "backgroundColor", "fontSize", "addClasses", "removeClasses"]),
  value: z.string().max(200).nullish(),
  snippet: z.enum(["text", "box", "image", "button"]).nullish(),
  position: z.enum(["before", "after", "inside-start", "inside-end"]).nullish(),
}).strict();

const kindsNeedingValue = new Set(["text", "color", "backgroundColor", "fontSize", "addClasses", "removeClasses"]);

export const WalyActionResultSchema = z.object({
  action: WalyActionSchema,
  title: z.string().trim().min(1).max(120).nullish(),
  // What a board should show. The chooser writes it; null for every other action.
  brief: z.string().trim().min(1).max(1_000).nullish(),
  confidence: z.number().min(0).max(1),
  edit: WalyElementEditSchema.nullish(),
  requestType: WalyRequestTypeSchema.optional(),
  variationCount: WalyVariationCountSchema.nullish(),
}).strict().refine((result) => {
  const edit = result.edit;
  if ((result.action === "edit_element") !== (edit != null)) return false;
  if ((result.action === "board") !== (result.brief != null)) return false;
  if ((result.action === "variations") !== (result.variationCount != null)) return false;
  if (result.requestType) {
    if (result.action === "edit_screen" && result.requestType !== "edit_scoped" && result.requestType !== "edit_full") return false;
    if (result.action === "variations" && result.requestType !== "variations") return false;
    if (result.action === "create_screen" && result.requestType !== "create_screen") return false;
    if (result.action === "create_flow" && result.requestType !== "create_flow") return false;
    if ((result.action === "write_doc" || result.action === "edit_doc") && result.requestType !== "document") return false;
    if (result.action === "answer" && result.requestType !== "answer") return false;
  }
  if (!edit) return true;
  if (edit.kind === "move") return edit.position != null;
  if (edit.kind === "insert") return edit.snippet != null;
  if (kindsNeedingValue.has(edit.kind)) return edit.value != null;
  return true;
}, "edit is present exactly when action is edit_element. brief is present exactly when action is board. variationCount is present exactly when action is variations. requestType must match the action. move needs position, insert needs snippet, and text, color, backgroundColor, fontSize, addClasses, and removeClasses need value.");
export type WalyActionResult = z.infer<typeof WalyActionResultSchema>;

export const WalyDocResultSchema = z.object({
  title: z.string().trim().min(1).max(120),
  markdown: z.string().max(30_000),
  // Legacy connectors return Markdown alone. Rich fragments are sanitized by Docs on import.
  html: z.string().max(30_000).trim().min(1).optional(),
}).strict();
export type WalyDocResult = z.infer<typeof WalyDocResultSchema>;

const DrawingID = z.string().regex(/^[a-z][a-z0-9_-]{0,23}$/);
export const WalyDrawingResultSchema = z.object({
  title: z.string().trim().min(1).max(80),
  nodes: z.array(z.object({
    id: DrawingID,
    label: z.string().trim().min(1).max(140),
    shape: z.enum(["box", "decision", "terminal", "note"]),
    column: z.number().int().min(0).max(7),
    row: z.number().int().min(0).max(7),
  }).strict()).min(1).max(20),
  edges: z.array(z.object({
    from: DrawingID,
    to: DrawingID,
    label: z.string().trim().max(36).nullable(),
  }).strict()).max(32),
}).strict().refine(({ nodes, edges }) => {
  const ids = new Set(nodes.map((node) => node.id));
  const positions = new Set(nodes.map((node) => `${node.column},${node.row}`));
  const connections = new Set(edges.map((edge) => `${edge.from}:${edge.to}`));
  return ids.size === nodes.length && positions.size === nodes.length
    && connections.size === edges.length
    && edges.every(({ from, to }) => from !== to && ids.has(from) && ids.has(to));
}, "A drawing needs distinct nodes and positions, with connections between existing nodes.");

export type WalyDrawingResult = z.infer<typeof WalyDrawingResultSchema>;
