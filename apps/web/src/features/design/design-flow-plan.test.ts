import { describe, expect, it } from "vitest";
import type { StoredFlowPlan } from "@meld/contracts";
import {
  FLOW_PLAN_BLOCK_MAX_CHARS,
  PLAN_INSTRUCTION_MAX_CHARS,
  adoptExistingScreens,
  buildFlowBatchInstruction,
  buildFlowPlanInstruction,
  formatFlowPlanBlock,
  handoffEdits,
  handoffInstruction,
  handoffProgressText,
  isBoardScreen,
  parseFlowPlanInstruction,
  partitionCanvasScreens,
  releaseMiddleScreens,
  renameCollidingKeys,
  splitFlowBatches,
  stampFlowHandOff,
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
      projectName: "Pocket Picnic",
      doc: { title: "Plan", text: "1. Verify phone" },
      existingScreens: [{ key: "home", name: "Home" }],
      boards: [{ key: "welcome", name: "Design System" }],
      existingFlows: ["Checkout"],
    });
    expect(JSON.parse(json)).toEqual({
      request: "Design onboarding from my doc",
      projectName: "Pocket Picnic",
      doc: { title: "Plan", text: "1. Verify phone" },
      existingScreens: [{ key: "home", name: "Home" }],
      boards: [{ key: "welcome", name: "Design System" }],
      existingFlows: ["Checkout"],
    });
  });

  it("cuts only the doc to stay under the task limit, counting JSON escapes", () => {
    const json = buildFlowPlanInstruction({
      request: "Design it",
      projectName: "",
      doc: { title: "Long", text: '"'.repeat(11_000) },
      existingScreens: [],
      boards: [],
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
      request: "Design it", projectName: "Picnic", doc: { title: "Long", text: "a".repeat(15_000) },
      existingScreens: [], boards: [], existingFlows: [],
    }));
    expect(parsed.doc.text.length).toBe(12_000);
  });

  it("round-trips through parseFlowPlanInstruction", () => {
    const json = buildFlowPlanInstruction({
      request: "Design it", projectName: "Picnic", doc: { title: "Plan", text: "Steps" },
      existingScreens: [], boards: [], existingFlows: [],
    });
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

  it("keeps a key that reuses an existing screen", () => {
    const renamed = renameCollidingKeys(onboarding, new Set(["welcome"]), new Set(["welcome"]));
    expect(renamed.screens.map((item) => item.key)).toEqual(["welcome", "verify", "done", "forgot", "error"]);
    expect(renamed).toBe(onboarding);
  });
});

describe("boards and existing screens", () => {
  it("treats a design system and a board- key as boards, and app screens as screens", () => {
    const rows = [
      { key: "choose-vibe", name: "Choose Your Vibe" },
      { key: "home", name: "Your Picnic Plans" },
      { key: "welcome", name: "Design System" },
      { key: "board-mood", name: "Picnic colours" },
    ];
    expect(rows.filter(isBoardScreen).map((item) => item.key)).toEqual(["welcome", "board-mood"]);
    expect(partitionCanvasScreens(rows)).toEqual({
      screens: [
        { key: "choose-vibe", name: "Choose Your Vibe" },
        { key: "home", name: "Your Picnic Plans" },
      ],
      boards: [
        { key: "welcome", name: "Design System" },
        { key: "board-mood", name: "Picnic colours" },
      ],
    });
    expect(isBoardScreen({ key: "dash", name: "Dashboard" })).toBe(false);
  });

  it("adopts an existing screen only when the flow starts or ends on it", () => {
    const plan = {
      screens: [
        screen("welcome"),
        { ...screen("vibe"), name: "Choose Your Vibe" },
        { ...screen("plans"), name: "Your Picnic Plans" },
      ],
      links: [{ from: "welcome", to: "plans", label: "Open" }, { from: "vibe", to: "plans", label: "Next" }],
    };
    const existing = [
      { key: "choose-vibe", name: "Choose Your Vibe" },
      { key: "home", name: "Your Picnic Plans" },
    ];
    const adopted = adoptExistingScreens(plan, existing);
    expect(adopted.screens.map((item) => item.key)).toEqual(["welcome", "vibe", "home"]);
    expect(adopted.links).toEqual([
      { from: "welcome", to: "home", label: "Open" },
      { from: "vibe", to: "home", label: "Next" },
    ]);
    expect(adoptExistingScreens(plan, [{ key: "ok", name: "OK" }])).toBe(plan);

    const start = {
      screens: [{ ...screen("start"), name: "Home" }, screen("next")],
      links: [{ from: "start", to: "next", label: "Plan A Picnic" }],
    };
    const started = adoptExistingScreens(start, [{ key: "home", name: "Home" }]);
    expect(started.screens.map((item) => item.key)).toEqual(["home", "next"]);
    expect(started.links[0]).toEqual({ from: "home", to: "next", label: "Plan A Picnic" });
  });

  it("gives a middle screen its own key and records the hand-off", () => {
    const plan = {
      screens: [
        { ...screen("home", "main", null, "Plans."), name: "Plans" },
        { ...screen("choose-vibe"), name: "Choose Your Vibe" },
        screen("basket"),
        screen("help", "side", "choose-vibe"),
      ],
      links: [
        { from: "home", to: "choose-vibe", label: "Plan A Picnic" },
        { from: "choose-vibe", to: "basket", label: "Choose This Vibe" },
        { from: "choose-vibe", to: "help", label: "Help" },
      ],
    };
    const existing = [
      { key: "home", name: "Home" },
      { key: "choose-vibe", name: "Choose Your Vibe" },
    ];
    const released = releaseMiddleScreens(plan, existing);
    expect(released.screens.map((item) => item.key)).toEqual(["home", "choose-vibe-2", "basket", "help"]);
    expect(released.screens[3]?.from).toBe("choose-vibe-2");
    expect(released.links.map((link) => link.from)).toEqual(["home", "choose-vibe-2", "choose-vibe-2"]);
    expect(released.links[0]?.to).toBe("choose-vibe-2");
    const stamped = stampFlowHandOff(released, existing);
    expect(stamped.entryFrom).toBe("home");
    expect(stamped.exitTo).toBeNull();
    expect(stamped.screens[0]?.name).toBe("Home");
    const edits = handoffEdits(stamped, new Set(["home"]));
    expect(edits).toEqual([{
      screenKey: "home",
      screenName: "Home",
      buttons: [{ label: "Plan A Picnic", to: "choose-vibe-2" }],
    }]);
    expect(handoffProgressText("Home", ["Plan A Picnic"])).toBe("Adding the Plan A Picnic button to Home…");
    expect(handoffInstruction(edits[0]!)).toContain('data-meld-action="choose-vibe-2"');
    expect(handoffInstruction(edits[0]!)).toContain("Keep every other part of the screen the same");
    expect(releaseMiddleScreens(plan, [{ key: "other", name: "Other" }])).toBe(plan);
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

  it("leaves reused screens out of the batches", () => {
    expect(splitFlowBatches(onboarding, new Set(["verify", "done"]))).toEqual([["welcome", "forgot", "error"]]);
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
