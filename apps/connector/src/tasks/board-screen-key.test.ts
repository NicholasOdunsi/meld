import { describe, expect, it } from "vitest";
import { isBoardGenerationInstruction, withBoardScreenKeys } from "./board-screen-key";

const screen = {
  markup: "<p>Board</p>",
  styles: "",
  script: null,
  actions: [{ id: "stay", label: "Look", targetScreenKey: "welcome" as string | null, targetScreenId: null }],
};

describe("board screen keys", () => {
  it("recognises the board generator's instruction", () => {
    expect(isBoardGenerationInstruction("Make ONE wide board on a single desktop screen.")).toBe(true);
    expect(isBoardGenerationInstruction("Design an onboarding flow")).toBe(false);
  });

  it("prefixes a screen key and retargets a link that used it", () => {
    const batch = withBoardScreenKeys({
      screens: [{ ...screen, screenKey: "welcome" }],
    });
    expect(batch.screens[0]?.screenKey).toBe("board-welcome");
    expect(batch.screens[0]?.actions[0]?.targetScreenKey).toBe("board-welcome");
  });

  it("leaves a key that already starts with board-", () => {
    const batch = withBoardScreenKeys({
      screens: [{ ...screen, screenKey: "board-mood", actions: [] }],
    });
    expect(batch.screens[0]?.screenKey).toBe("board-mood");
  });

  it("keeps a 64-character key valid", () => {
    const batch = withBoardScreenKeys({
      screens: [{ ...screen, screenKey: "a".repeat(64), actions: [] }],
    });
    const key = batch.screens[0]?.screenKey ?? "";
    expect(key.startsWith("board-")).toBe(true);
    expect(key.length).toBeLessThanOrEqual(64);
    expect(key).toMatch(/^[a-z][a-z0-9_-]{0,63}$/);
  });
});
