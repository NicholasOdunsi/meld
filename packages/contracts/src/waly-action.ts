import { z } from "zod";

export const WalyActionSchema = z.enum(["site_to_canvas", "prototype", "edit_screen", "write_doc", "edit_doc", "draw", "answer"]);
export const WalyActionResultSchema = z.object({
  action: WalyActionSchema,
  title: z.string().trim().min(1).max(120).nullish(),
  confidence: z.number().min(0).max(1),
}).strict();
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
