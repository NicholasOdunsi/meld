import { describe, expect, it } from "vitest";
import { WalyActionResultSchema } from "@meld/contracts";
import { WALY_ACTION_RESPONSE_SCHEMA, WALY_ACTION_SYSTEM_PROMPT } from "./waly-action-prompt";

const unchanged = [
  "Use site_to_canvas when the user wants to display the project's existing website or live preview on Orion's Canvas.",
  "Use create_screen when requestType is create_screen. Give it a short title.",
  "Use edit_screen when requestType is edit_scoped or edit_full, especially when a circled Canvas screen is in the workspace context.",
  "Use write_doc when the user asks to write a new document, plan, or notes for Orion Docs. Give it a short title when useful.",
  "Use edit_doc for revisions AND formatting of the open draft.",
  "A formatting request explicitly targeting a Canvas design or website belongs to that surface.",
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

  // The owner said "I said onboarding plan, not avoidance plan" with the draft open and
  // got a second document instead of a fixed one.
  it("treats a correction to the open draft as edit_doc", () => {
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("a correction, redo, rewrite, rename, or change of topic");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("I said onboarding plan, not avoidance plan");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("only when the user clearly asks for another, new, or separate document");
  });

  it("mentions edit_element and the schema allows the edit object", () => {
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("Use edit_element when");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("make this red");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("#ef4444");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("move this under the header");
    expect(WALY_ACTION_SYSTEM_PROMPT).toContain("get rid of this");

    const schema = WALY_ACTION_RESPONSE_SCHEMA;

    expect(schema.additionalProperties).toBe(false);
    expect(schema.required).toEqual(["action", "confidence", "title", "brief", "edit", "requestType", "variationCount"]);
    expect(schema.properties.action.enum).toContain("edit_element");

    const edit = schema.properties.edit.anyOf[0];
    if (!edit || !("properties" in edit)) throw new Error("Expected an edit object schema");
    expect(edit.type).toBe("object");
    expect(edit.additionalProperties).toBe(false);
    expect(edit.required).toEqual(["kind", "value", "snippet", "position"]);
    expect(edit.properties.kind.enum).toEqual([
      "remove", "insert", "move", "text", "color", "backgroundColor", "fontSize", "addClasses", "removeClasses",
    ]);
    expect(edit.properties.value.anyOf).toEqual([{ type: "string", maxLength: 200 }, { type: "null" }]);
    expect(edit.properties.snippet.anyOf[0]).toEqual({ type: "string", enum: ["text", "box", "image", "button"] });
    expect(edit.properties.position.anyOf[0]).toEqual({ type: "string", enum: ["before", "after", "inside-start", "inside-end"] });
    expect(schema.properties.edit.anyOf[1]).toEqual({ type: "null" });

    const sample = {
      action: "edit_element",
      confidence: 0.91,
      title: null,
      edit: { kind: "color", value: "#ef4444", snippet: null, position: null },
      requestType: "edit_scoped",
      variationCount: null,
    };
    expect(WalyActionResultSchema.parse(sample).edit).toEqual({ kind: "color", value: "#ef4444", snippet: null, position: null });
  });

  // A design system, a mood board, and a journey map are boards to look at.
  // Onboarding screens are a prototype the owner clicks through.
  it("routes a visual board to board and clickable screens to prototype", () => {
    const prompt = WALY_ACTION_SYSTEM_PROMPT;
    expect(prompt).toContain("Use board when");
    expect(prompt).toContain("never create_screen or create_flow");
    expect(prompt).toContain("\"show our colours and fonts on canvas\" is board");
    expect(prompt).toContain("\"make a style guide\" is board");
    expect(prompt).toContain("\"show our design system\" is board");
    expect(prompt).toContain("\"make a mood board\" is board");
    expect(prompt).toContain("\"lay out the user journey\" is board");
    expect(prompt).toContain("\"design the onboarding screens\" is create_flow");
    expect(prompt).toContain("\"first give me a doc explaining the app\" is document");
    expect(prompt).toContain("A journey map or mood board is board, not draw");
    expect(prompt).toContain("Set brief to null unless the action is board");

    expect(WALY_ACTION_RESPONSE_SCHEMA.properties.action.enum).toContain("board");
    expect(WALY_ACTION_RESPONSE_SCHEMA.properties.brief).toEqual({
      anyOf: [{ type: "string", maxLength: 1000 }, { type: "null" }],
    });
    expect(WalyActionResultSchema.parse({
      action: "board",
      confidence: 0.94,
      title: "Design system",
      brief: "Show the colours and fonts.",
      edit: null,
      requestType: "create_screen",
      variationCount: null,
    }).brief).toBe("Show the colours and fonts.");
  });
});
