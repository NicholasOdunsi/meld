import { describe, expect, it } from "vitest";
import { SCREEN_LINKS_MAX, screenLinks } from "./screen-links";

const none = new Map<string, string>();

describe("screenLinks", () => {
  it("takes a legacy screen's own and layout actions that name a screen key", () => {
    expect(screenLinks({
      sourceKind: "legacy",
      actions: [
        { label: "Get started", targetScreenKey: "signup" },
        { label: "Help", targetScreenKey: null },
        { label: "Later" },
      ],
      layoutActions: [{ label: "Home", targetScreenKey: "home" }],
      links: [],
      nameByKey: none,
    })).toEqual([
      { label: "Get started", targetKey: "signup" },
      { label: "Home", targetKey: "home" },
    ]);
  });

  it("names an html or react link after the screen it opens", () => {
    expect(screenLinks({
      sourceKind: "react",
      actions: [],
      layoutActions: [],
      links: ["settings", "missing"],
      nameByKey: new Map([["settings", "Settings"]]),
    })).toEqual([
      { label: "Settings", targetKey: "settings" },
      { label: "missing", targetKey: "missing" },
    ]);
  });

  it("drops bad keys and blank labels, trims labels to 80 and keeps at most 40", () => {
    expect(screenLinks({
      sourceKind: "legacy",
      actions: [
        { label: "x".repeat(120), targetScreenKey: "ok" },
        { label: "   ", targetScreenKey: "ok2" },
        { label: "Bad", targetScreenKey: "Bad Key" },
      ],
      layoutActions: [],
      links: [],
      nameByKey: none,
    })).toEqual([{ label: "x".repeat(80), targetKey: "ok" }]);
    const many = Array.from({ length: 60 }, (_, index) => ({ label: `L${index}`, targetScreenKey: `k${index}` }));
    expect(screenLinks({ sourceKind: "legacy", actions: many, layoutActions: [], links: [], nameByKey: none }))
      .toHaveLength(SCREEN_LINKS_MAX);
  });

  it("keeps one copy of a repeated link", () => {
    expect(screenLinks({
      sourceKind: "html",
      actions: [],
      layoutActions: [],
      links: ["a", "a"],
      nameByKey: new Map([["a", "A"]]),
    })).toEqual([{ label: "A", targetKey: "a" }]);
  });
});
