import { describe, expect, it } from "vitest";
import { WalyActionResultSchema } from "@meld/contracts";
import { WALY_ACTION_RESPONSE_SCHEMA, WALY_ACTION_SYSTEM_PROMPT } from "./waly-action-prompt";

const unchanged = [
  "Use site_to_canvas when the user wants to display the project's existing website or live preview on Orion's Canvas.",
  "Use prototype when the user wants a new prototype, mockup, or design screen on Canvas. Give it a short title.",
  "Use edit_screen when the user wants to change an existing Canvas design screen, especially when a circled Canvas screen is in the workspace context.",
  "Use write_doc when the user asks to write a new document, plan, or notes for Orion Docs. Give it a short title when useful.",
  "Use edit_doc when the user asks to revise the open draft, such as adding a section or rewriting its introduction. The workspace context identifies the open draft.",
  "Use draw when the user asks to sketch a workflow, diagram, boxes and arrows, or notes as editable shapes on Canvas.",
  "Use answer for other requests, including editing live website code or questions about how the app works.",
  "When an action is plausible but uncertain, give it confidence below 0.7.",
];

describe("waly action prompt", () => {
  it("keeps the other action instructions", () => {
    for (const line of unchanged) {
      expect(WALY_ACTION_SYSTEM_PROMPT).toContain(line);
    }
  });

  it("mentions edit_element and the schema allows the edit object", () => {
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("Use edit_element when");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("make this red");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("#ef4444");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("move this under the header");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("get rid of this");

    const schema = WALY_ACTION_RESPONSE_SCHEMA as {
      additionalProperties: boolean;
      required: string[];
      properties: {
        action: { enum: string[] };
        edit: {
          anyOf: [
            {
              type: string;
              additionalProperties: boolean;
              required: string[];
              properties: {
                kind: { enum: string[] };
                value: { anyOf: Array<{ type: string; maxLength?: number }> };
                snippet: { anyOf: Array<{ type: string; enum?: string[] }> };
                position: { anyOf: Array<{ type: string; enum?: string[] }> };
              };
            },
            { type: string },
          ];
        };
      };
    };

    expect(schema.additionalProperties).toBe(false);
    expect(schema.required).toEqual(["action", "confidence", "title", "edit"]);
    expect(schema.properties.action.enum).toContain("edit_element");

    const edit = schema.properties.edit.anyOf[0];
    expect(edit?.type).toBe("object");
    expect(edit?.additionalProperties).toBe(false);
    expect(edit?.required).toEqual(["kind", "value", "snippet", "position"]);
    expect(edit?.properties.kind.enum).toEqual([
      "remove", "insert", "move", "text", "color", "backgroundColor", "fontSize", "addClasses", "removeClasses",
    ]);
    expect(edit?.properties.value.anyOf).toEqual([{ type: "string", maxLength: 200 }, { type: "null" }]);
    expect(edit?.properties.snippet.anyOf?.[0]?.enum).toEqual(["text", "box", "image", "button"]);
    expect(edit?.properties.position.anyOf?.[0]?.enum).toEqual(["before", "after", "inside-start", "inside-end"]);
    expect(schema.properties.edit.anyOf[1]).toEqual({ type: "null" });

    const sample = {
      action: "edit_element",
      confidence: 0.91,
      title: null,
      edit: { kind: "color", value: "#ef4444", snippet: null, position: null },
    };
    expect(WalyActionResultSchema.parse(sample).edit).toEqual({ kind: "color", value: "#ef4444", snippet: null, position: null });
  });
});
