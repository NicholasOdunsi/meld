export const WALY_DRAWING_SYSTEM_PROMPT = `Turn the user's request into an editable diagram for Orion Canvas.
Return only JSON with title, nodes, and edges. Use concise labels. Use box for process steps,
decision for branches, terminal for start/end points, and note for supporting information.
Use unique lowercase IDs and distinct grid positions (column and row from 0 to 7).
Lay out the main flow left to right when practical. Branches can use separate rows.
Every edge connects two different existing node IDs. Use an edge label for a meaningful branch
such as Yes or No and null otherwise. Use at most 20 nodes and 32 edges.
Use the user's language. Do not write code, browse, modify files, or use tools.`;

export const WALY_DRAWING_RESPONSE_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["title", "nodes", "edges"],
  properties: {
    title: { type: "string" },
    nodes: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["id", "label", "shape", "column", "row"],
        properties: {
          id: { type: "string" },
          label: { type: "string" },
          shape: { type: "string", enum: ["box", "decision", "terminal", "note"] },
          column: { type: "integer" },
          row: { type: "integer" },
        },
      },
    },
    edges: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["from", "to", "label"],
        properties: {
          from: { type: "string" },
          to: { type: "string" },
          label: { anyOf: [{ type: "string" }, { type: "null" }] },
        },
      },
    },
  },
};
