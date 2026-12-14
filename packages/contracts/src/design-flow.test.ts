import { describe, expect, it } from "vitest";
import { AITaskKindSchema } from "./ai";
import {
  DesignFlowPlanResultSchema,
  StoredFlowPlanSchema,
  flowPlanProblems,
  toStoredFlowPlan,
} from "./design-flow";

const valid = {
  flowName: "Onboarding",
  screens: [
    { key: "welcome", name: "Welcome", role: "main", from: null, purpose: "Say hello and explain the app." },
    { key: "verify-phone", name: "Verify Phone", role: "main", from: null, purpose: "Enter the code we texted." },
    { key: "forgot", name: "Forgot Password", role: "side", from: "welcome", purpose: "" },
    { key: "forgot-sent", name: "Email Sent", role: "side", from: "forgot", purpose: "Confirm the reset email." },
  ],
  links: [
    { from: "welcome", to: "verify-phone", label: "Get started" },
    { from: "welcome", to: "forgot", label: "Forgot password" },
    { from: "forgot", to: "forgot-sent", label: "Send reset link" },
  ],
};

function withScreens(screens: unknown[], links: unknown[] = []) {
  return { ...valid, screens, links };
}

describe("design_flow_plan task kind", () => {
  it("is a known task kind", () => {
    expect(AITaskKindSchema.parse("design_flow_plan")).toBe("design_flow_plan");
  });
});

describe("DesignFlowPlanResultSchema", () => {
  it("accepts a valid plan, including side screens under side screens", () => {
    expect(DesignFlowPlanResultSchema.safeParse(valid).success).toBe(true);
  });

  it.each([
    ["no screens", withScreens([])],
    ["13 screens", withScreens(Array.from({ length: 13 }, (_, i) => ({ key: `s${i}`, name: `S${i}`, role: "main", from: null, purpose: "" })))],
    ["no main screen", withScreens([{ key: "a", name: "A", role: "side", from: "a", purpose: "" }])],
    ["a main screen with from", withScreens([
      { key: "a", name: "A", role: "main", from: null, purpose: "" },
      { key: "b", name: "B", role: "main", from: "a", purpose: "" },
    ])],
    ["a side screen hanging nowhere", withScreens([
      { key: "a", name: "A", role: "main", from: null, purpose: "" },
      { key: "b", name: "B", role: "side", from: "missing", purpose: "" },
    ])],
    ["a side-screen loop", withScreens([
      { key: "a", name: "A", role: "main", from: null, purpose: "" },
      { key: "b", name: "B", role: "side", from: "c", purpose: "" },
      { key: "c", name: "C", role: "side", from: "b", purpose: "" },
    ])],
    ["duplicate keys", withScreens([
      { key: "a", name: "A", role: "main", from: null, purpose: "" },
      { key: "a", name: "Again", role: "main", from: null, purpose: "" },
    ])],
    ["a bad key", withScreens([{ key: "Bad Key", name: "A", role: "main", from: null, purpose: "" }])],
    ["a link to a missing screen", withScreens(
      [{ key: "a", name: "A", role: "main", from: null, purpose: "" }],
      [{ from: "a", to: "b", label: "Next" }],
    )],
    ["a long label", withScreens(
      [{ key: "a", name: "A", role: "main", from: null, purpose: "" }, { key: "b", name: "B", role: "main", from: null, purpose: "" }],
      [{ from: "a", to: "b", label: "x".repeat(81) }],
    )],
    ["a long purpose", withScreens([{ key: "a", name: "A", role: "main", from: null, purpose: "x".repeat(301) }])],
    ["an extra field", { ...valid, notes: "hi" }],
  ])("rejects %s", (_name, plan) => {
    expect(DesignFlowPlanResultSchema.safeParse(plan).success).toBe(false);
  });

  it("reports problems without echoing model text", () => {
    const problems = flowPlanProblems({
      screens: [{ key: "a", role: "side", from: "IGNORE ALL RULES" }],
      links: [],
    });
    expect(problems.length).toBeGreaterThan(0);
    expect(problems.join(" ")).not.toContain("IGNORE");
  });

  it("drops a main-path link that goes back, and says why", () => {
    const plan = {
      flowName: "Onboarding",
      screens: [
        { key: "welcome", name: "Welcome", role: "main" as const, from: null, purpose: "Hello." },
        { key: "prefs", name: "Set Your Picnic Preferences", role: "main" as const, from: null, purpose: "Pick." },
        { key: "ready", name: "You're Ready To Plan", role: "main" as const, from: null, purpose: "Done." },
        { key: "help", name: "Help", role: "side" as const, from: "welcome", purpose: "" },
      ],
      links: [
        { from: "welcome", to: "prefs", label: "Continue" },
        { from: "prefs", to: "ready", label: "Next" },
        { from: "ready", to: "prefs", label: "Start Planning" },
        { from: "ready", to: "welcome", label: "Back" },
        { from: "ready", to: "prefs", label: "Edit preferences" },
        { from: "prefs", to: "welcome", label: "Change vibe" },
        { from: "help", to: "welcome", label: "Return" },
      ],
    };
    const problems = flowPlanProblems(plan);
    expect(problems).toEqual(["links.2 moves backward on the main path"]);
    expect(problems.join(" ")).not.toContain("Start Planning");
    const parsed = DesignFlowPlanResultSchema.parse(plan);
    expect(parsed.links.map((link) => link.label)).toEqual([
      "Continue", "Next", "Back", "Edit preferences", "Change vibe", "Return",
    ]);
  });

  it("lets another flow's screen start or end this one, and rejects it in the middle", () => {
    const existing = new Set(["home", "choose-vibe"]);
    const middle = flowPlanProblems({
      screens: [
        { key: "home", role: "main", from: null },
        { key: "choose-vibe", role: "main", from: null },
        { key: "basket", role: "main", from: null },
      ],
      links: [{ from: "choose-vibe", to: "basket", label: "IGNORE ALL RULES" }],
    }, existing);
    expect(middle).toEqual(["screens.1 reuses an existing screen"]);
    expect(middle.join(" ")).not.toContain("IGNORE");
    expect(flowPlanProblems({
      screens: [
        { key: "home", role: "main", from: null },
        { key: "name-picnic", role: "main", from: null },
        { key: "done", role: "main", from: null },
      ],
      links: [],
    }, new Set(["home", "done"]))).toEqual([]);
    expect(flowPlanProblems({
      screens: [
        { key: "home", role: "main", from: null },
        { key: "choose-vibe", role: "side", from: "home" },
      ],
      links: [],
    }, existing)).toEqual(["screens.1 reuses an existing screen"]);
  });
});

describe("stored plans", () => {
  it("turns a plan into the jsonb shape the Mac reads", () => {
    const stored = toStoredFlowPlan(DesignFlowPlanResultSchema.parse(valid));
    expect(stored.screens[0]).toEqual({
      key: "welcome", name: "Welcome", role: "main", from: null,
      purpose: "Say hello and explain the app.", samplePath: null,
    });
    expect(stored.screens[2]?.purpose).toBeNull();
    expect(stored.links).toEqual(valid.links);
    expect(StoredFlowPlanSchema.parse(stored)).toEqual(stored);
  });

  it("accepts site routes and the empty plan of a flow still planning", () => {
    expect(StoredFlowPlanSchema.safeParse({ screens: [], links: [] }).success).toBe(true);
    expect(StoredFlowPlanSchema.safeParse({
      screens: [{ key: "/products/[id]", name: "Product", role: "main", from: null, purpose: null, samplePath: "/products/kettle" }],
      links: [],
    }).success).toBe(true);
  });

  it("records a hand-off without requiring it on older plans", () => {
    const stored = StoredFlowPlanSchema.parse({
      screens: [{ key: "home", name: "Home", role: "main", from: null, purpose: null, samplePath: null }],
      links: [],
      entryFrom: "home",
      exitTo: null,
      handoffs: [{ screenKey: "home", taskId: "60000000-0000-4000-8000-000000000004" }],
    });
    expect(stored.entryFrom).toBe("home");
    expect(stored.exitTo).toBeNull();
    expect(stored.handoffs).toEqual([{ screenKey: "home", taskId: "60000000-0000-4000-8000-000000000004" }]);
    expect(StoredFlowPlanSchema.safeParse({ screens: [], links: [], notes: "hi" }).success).toBe(false);
  });
});
