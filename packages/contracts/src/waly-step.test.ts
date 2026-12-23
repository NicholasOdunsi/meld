import { describe, expect, it } from "vitest";
import { AITaskKindSchema } from "./ai";
import { WALY_STEP_FIXTURES } from "./waly-step-fixtures";
import {
  WALY_STEP_TOOLS,
  WalyStepResultSchema,
  walyStepPlanMatches,
  walyStepToolNames,
} from "./waly-step";

const board = {
  say: "I'll put your colours and fonts on the canvas.",
  steps: [{
    tool: "make_board",
    brief: "Show the colours and fonts.",
    title: "Colours and fonts",
  }],
  done: true,
};

describe("Waly step contract", () => {
  it("names every tool and the task kind", () => {
    expect(WALY_STEP_TOOLS).toEqual([
      "open", "close", "focus", "read_doc", "write_doc", "edit_doc", "design_flow",
      "create_screen", "variations", "edit_screen", "make_board", "draw", "edit_element", "show_site", "ask", "say",
    ]);
    expect(AITaskKindSchema.parse("waly_step")).toBe("waly_step");
  });

  it("accepts a short plan and a plan with no steps", () => {
    expect(WalyStepResultSchema.parse(board).steps).toHaveLength(1);
    expect(WalyStepResultSchema.parse({ say: null, steps: [], done: true })).toEqual({
      say: null,
      steps: [],
      done: true,
    });
    expect(WalyStepResultSchema.parse({
      say: null,
      steps: [{ tool: "open", pane: "canvas" }, { tool: "show_site" }, { tool: "say", text: "Done." }],
      done: false,
    }).steps.map((step) => step.tool)).toEqual(["open", "show_site", "say"]);
  });

  it("accepts each tool's arguments and rejects a bad edit", () => {
    const steps = [
      { tool: "close", pane: "docs" },
      { tool: "focus", target: "screen", id: "home" },
      { tool: "read_doc", id: "doc-picnic" },
      { tool: "write_doc", brief: "A plan.", title: null },
      { tool: "edit_doc", id: "doc-picnic", brief: "Add a checklist." },
      {
        tool: "design_flow",
        brief: "Onboarding.",
        title: "Onboarding",
        docIds: ["doc-picnic"],
        reuseKeys: ["home"],
        endOn: "home",
      },
      { tool: "edit_screen", id: "home", brief: "Make the title larger." },
      { tool: "draw", brief: "A sketch of the picnic flow." },
      { tool: "ask", question: "Which picnic?", answers: ["Park", "Beach"] },
      {
        tool: "edit_element",
        edit: { kind: "move", value: null, snippet: null, position: "after" },
      },
    ];
    expect(WalyStepResultSchema.parse({ say: "Working.", steps, done: false }).steps).toHaveLength(steps.length);
    expect(WalyStepResultSchema.safeParse({
      say: null,
      steps: [{
        tool: "edit_element",
        edit: { kind: "color", value: null, snippet: null, position: null },
      }],
      done: true,
    }).success).toBe(false);
  });

  it("rejects extra fields, oversized text, and too many steps", () => {
    expect(WalyStepResultSchema.safeParse({ ...board, extra: true }).success).toBe(false);
    expect(WalyStepResultSchema.safeParse({ ...board, say: "x".repeat(201) }).success).toBe(false);
    expect(WalyStepResultSchema.safeParse({
      say: null,
      steps: [{ tool: "draw", brief: "x".repeat(1_001) }],
      done: true,
    }).success).toBe(false);
    expect(WalyStepResultSchema.safeParse({
      say: null,
      steps: Array.from({ length: 13 }, () => ({ tool: "show_site" })),
      done: true,
    }).success).toBe(false);
    expect(WalyStepResultSchema.safeParse({
      say: null,
      steps: [{ tool: "open", pane: "terminal" }],
      done: true,
    }).success).toBe(false);
    expect(WalyStepResultSchema.safeParse({
      say: null,
      steps: [{ tool: "design_flow", brief: "Onboarding." }],
      done: true,
    }).success).toBe(false);
  });

  it("allows a full rewrite of an existing screen", () => {
    expect(WalyStepResultSchema.parse({
      say: "I'll restyle that screen.",
      requestType: "edit_full",
      steps: [{ tool: "edit_screen", id: "home", brief: "Make it dark." }],
      done: true,
    }).requestType).toBe("edit_full");
  });

  it("rejects screen tools on a document plan", () => {
    expect(WalyStepResultSchema.safeParse({
      say: "I'll write that up.",
      requestType: "document",
      steps: [{ tool: "write_doc", brief: "Explain the app.", title: "App" }],
      done: true,
    }).success).toBe(true);
    expect(WalyStepResultSchema.safeParse({
      say: "I'll design it.",
      requestType: "document",
      steps: [{
        tool: "design_flow",
        brief: "The app.",
        title: "App",
        docIds: [],
        reuseKeys: [],
        endOn: null,
      }],
      done: true,
    }).success).toBe(false);
  });

  it("accepts a mixed doc-then-screens plan labelled document", () => {
    expect(WalyStepResultSchema.safeParse({
      say: "I'll write the doc, then design the screens.",
      requestType: "document",
      steps: [
        { tool: "write_doc", brief: "Explain the app.", title: "App" },
        { tool: "design_flow", brief: "The app.", title: "App", docIds: [], reuseKeys: [], endOn: null },
      ],
      done: true,
    }).success).toBe(true);
  });

  it("accepts a restyle beside options for another screen, but not for the same one", () => {
    const plan = (edited: string) => WalyStepResultSchema.safeParse({
      say: null,
      requestType: "edit_full",
      steps: [
        { tool: "edit_screen", id: edited, brief: "Make it dark." },
        { tool: "variations", id: "profile", brief: "Two options.", count: 2 },
      ],
      done: true,
    }).success;
    expect(plan("home")).toBe(true);
    expect(plan("profile")).toBe(false);
  });

  it("accepts the recorded plans and matches their tools in order", () => {
    expect(WALY_STEP_FIXTURES.map((fixture) => fixture.id)).toEqual([
      "colours-and-fonts",
      "onboarding-flow",
      "write-then-design",
      "colours-doc-then-board",
      "show-site",
      "make-this-red",
    ]);
    for (const fixture of WALY_STEP_FIXTURES) {
      const parsed = WalyStepResultSchema.parse(fixture.output);
      expect(walyStepToolNames(parsed)).toEqual([...fixture.tools]);
      expect(walyStepPlanMatches(
        ["open", ...fixture.tools, "say"],
        fixture.tools,
      )).toBe(true);
      expect(walyStepPlanMatches(["say"], fixture.tools)).toBe(false);
    }
  });
});
