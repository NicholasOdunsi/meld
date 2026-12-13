import { describe, expect, it } from "vitest";
import type { StoredFlowPlan } from "@meld/contracts";
import {
  FLOW_PLAN_BLOCK_MAX_CHARS,
  PLAN_INSTRUCTION_MAX_CHARS,
  buildFlowBatchInstruction,
  buildFlowPlanInstruction,
  formatFlowPlanBlock,
  parseFlowPlanInstruction,
  renameCollidingKeys,
  splitFlowBatches,
} from "./design-flow-plan";

function screen(key: string, role: "main" | "side" = "main", from: string | null = null, purpose: string | null = `What ${key} does.`) {
  return { key, name: key.charAt(0).toUpperCase() + key.slice(1), role, from, purpose, samplePath: null };
}

const onboarding: StoredFlowPlan = {
  screens: [screen("welcome"), screen("verify"), screen("done"), screen("forgot", "side", "welcome"), screen("error", "side", "verify")],
  links: [
    { from: "welcome", to: "verify", label: "Get started" },
    { from: "verify", to: "done", label: "Continue" },
    { from: "welcome", to: "forgot", label: "Forgot password" },
    { from: "verify", to: "error", label: "Try again" },
  ],
};

describe("buildFlowPlanInstruction", () => {
  it("sends the request, the doc and what the room already has as JSON", () => {
    const json = buildFlowPlanInstruction({
      request: "Design onboarding from my doc",
      doc: { title: "Plan", text: "1. Verify phone" },
      existingScreens: [{ key: "home", name: "Home" }],
      existingFlows: ["Checkout"],
    });
    expect(JSON.parse(json)).toEqual({
      request: "Design onboarding from my doc",
      doc: { title: "Plan", text: "1. Verify phone" },
      existingScreens: [{ key: "home", name: "Home" }],
      existingFlows: ["Checkout"],
    });
  });

  it("cuts only the doc to stay under the task limit, counting JSON escapes", () => {
    const json = buildFlowPlanInstruction({
      request: "Design it",
      doc: { title: "Long", text: '"'.repeat(11_000) },
      existingScreens: [],
      existingFlows: [],
    });
    expect(json.length).toBeLessThanOrEqual(PLAN_INSTRUCTION_MAX_CHARS);
    const parsed = JSON.parse(json);
    expect(parsed.request).toBe("Design it");
    expect(parsed.doc.title).toBe("Long");
    expect(parsed.doc.text.length).toBeGreaterThan(5_000);
    expect(parsed.doc.text.length).toBeLessThan(11_000);
  });

  it("keeps at most 12,000 characters of the doc", () => {
    const parsed = JSON.parse(buildFlowPlanInstruction({
      request: "Design it", doc: { title: "Long", text: "a".repeat(15_000) }, existingScreens: [], existingFlows: [],
    }));
    expect(parsed.doc.text.length).toBe(12_000);
  });

  it("round-trips through parseFlowPlanInstruction", () => {
    const json = buildFlowPlanInstruction({ request: "Design it", doc: { title: "Plan", text: "Steps" }, existingScreens: [], existingFlows: [] });
    expect(parseFlowPlanInstruction(json)).toEqual({ request: "Design it", doc: { title: "Plan", text: "Steps" } });
    expect(parseFlowPlanInstruction("not json")).toEqual({ request: "", doc: null });
    expect(parseFlowPlanInstruction(null)).toEqual({ request: "", doc: null });
  });
});

describe("renameCollidingKeys", () => {
  it("renames a taken key everywhere it's used", () => {
    const renamed = renameCollidingKeys(onboarding, new Set(["welcome", "welcome-2"]));
    expect(renamed.screens.map((item) => item.key)).toEqual(["welcome-3", "verify", "done", "forgot", "error"]);
    expect(renamed.screens[3]?.from).toBe("welcome-3");
    expect(renamed.links.map((link) => link.from)).toEqual(["welcome-3", "verify", "welcome-3", "verify"]);
  });

  it("keeps 64-character keys valid", () => {
    const long = "a".repeat(64);
    const renamed = renameCollidingKeys({ screens: [screen(long)], links: [] }, new Set([long]));
    expect(renamed.screens[0]?.key).toBe(`${"a".repeat(62)}-2`);
  });

  it("doesn't take another plan screen's key", () => {
    const plan = { screens: [screen("home"), screen("home-2")], links: [] };
    expect(renameCollidingKeys(plan, new Set(["home"])).screens.map((item) => item.key)).toEqual(["home-3", "home-2"]);
  });

  it("returns the same plan when nothing collides", () => {
    expect(renameCollidingKeys(onboarding, new Set(["other"]))).toBe(onboarding);
  });
});

describe("splitFlowBatches", () => {
  it("builds up to six screens in one go, in plan order", () => {
    expect(splitFlowBatches(onboarding)).toEqual([["welcome", "verify", "done", "forgot", "error"]]);
  });

  it("builds bigger flows main path first, then side screens", () => {
    const plan = { screens: [...["a", "b", "c", "d", "e", "f"].map((key) => screen(key)), screen("g", "side", "a"), screen("h", "side", "b")], links: [] };
    expect(splitFlowBatches(plan)).toEqual([["a", "b", "c", "d", "e", "f"], ["g", "h"]]);
  });

  it("keeps a long main path with no side screens in one batch", () => {
    const plan = { screens: ["a", "b", "c", "d", "e", "f", "g", "h", "i"].map((key) => screen(key)), links: [] };
    expect(splitFlowBatches(plan)).toEqual([["a", "b", "c", "d", "e", "f", "g", "h", "i"]]);
  });
});

describe("formatFlowPlanBlock", () => {
  it("lists this batch, the rest of the flow and the actions that must exist", () => {
    const block = formatFlowPlanBlock(onboarding, ["welcome", "verify", "done"]);
    expect(block.startsWith("FLOW PLAN")).toBe(true);
    expect(block).toContain('- welcome "Welcome" (main path): What welcome does.');
    expect(block).toContain("Other screens in this flow");
    expect(block).toContain('- forgot "Forgot"');
    expect(block).toContain('- on welcome: "Get started" -> verify');
    expect(block).toContain('- on welcome: "Forgot password" -> forgot');
    expect(block).toContain('- on verify: "Try again" -> error');
  });

  it("names the screen each side screen hangs under, and lists only this batch's actions", () => {
    const block = formatFlowPlanBlock(onboarding, ["forgot", "error"]);
    expect(block).toContain('- forgot "Forgot" (side screen under welcome)');
    expect(block).not.toContain('"Get started"');
  });

  it("shortens purposes to fit and never drops a screen of the batch", () => {
    const plan = { screens: Array.from({ length: 12 }, (_, i) => screen(`screen-${i}`, "main", null, "x".repeat(300))), links: [] };
    const block = formatFlowPlanBlock(plan, plan.screens.map((item) => item.key));
    expect(block.length).toBeLessThanOrEqual(FLOW_PLAN_BLOCK_MAX_CHARS);
    for (const item of plan.screens) expect(block).toContain(`- ${item.key} "`);
  });
});

describe("buildFlowBatchInstruction", () => {
  it("keeps the FLOW PLAN block whole and trims the doc", () => {
    const batch = ["welcome", "verify", "done", "forgot", "error"];
    const result = buildFlowBatchInstruction({
      request: "Design onboarding from my doc",
      doc: { title: "Plan", text: "Step. ".repeat(3_000) },
      plan: onboarding,
      batch,
      existingScreens: [{ key: "home", name: "Home" }],
      existingLayouts: [{ key: "app", name: "App shell" }],
      maxChars: 3_000,
    });
    expect(result.length).toBeLessThanOrEqual(3_000);
    expect(result.startsWith("Design onboarding from my doc\n\nBuild the screens from this document, “Plan”.")).toBe(true);
    expect(result).toContain(formatFlowPlanBlock(onboarding, batch));
    expect(result).toContain("- app: App shell");
    expect(result).toContain("- home: Home");
  });

  it("leaves the flow's own keys out of the room context", () => {
    const result = buildFlowBatchInstruction({
      request: "Design",
      doc: null,
      plan: onboarding,
      batch: ["forgot", "error"],
      existingScreens: [{ key: "welcome", name: "Welcome" }, { key: "home", name: "Home" }],
      existingLayouts: [],
    });
    expect(result).toContain("- home: Home");
    expect(result).not.toContain("- welcome: Welcome");
  });
});
