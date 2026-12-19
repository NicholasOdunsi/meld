import { describe, expect, it } from "vitest";
import { applyScreenEdits } from "./design-screen-edit";

const code = "  <button>Save</button>\r\n<p>Untouched</p>  ";
const screen = {
  screenId: "screen", baseVersionId: "base", flowNodeId: null,
  currentVersion: {
    id: "base", markup: "", styles: "", actions: [], sourceKind: "react" as const,
    files: { "App.tsx": code, "style.css": " /* hands off */\n" }, entry: "App.tsx",
  },
  editContext: { circles: [{ elements: [{
    path: [0], snippet: "<button>Save</button>", src: "App.tsx:2:23",
    bounds: { x: 20, y: 50, width: 40, height: 32 },
  }] }] },
};
const patch = (before: string, after = "Send") => ({
  edits: [{ path: "App.tsx", before, after }],
});

describe("scoped edits", () => {
  it("preserves every byte outside the circled button, including other files", () => {
    expect(applyScreenEdits(screen, patch("Save", "$&")).files).toEqual({
      "App.tsx": "  <button>$&</button>\r\n<p>Untouched</p>  ",
      "style.css": " /* hands off */\n",
    });
  });

  it("resolves a legacy circle to the stored button despite the synthetic page offsets", () => {
    const legacy = { ...screen, currentVersion: { id: "base", markup: code, styles: "", actions: [] } };
    expect(applyScreenEdits(legacy, patchMarkup("Save")).files.markup).toBe(code.replace("Save", "Send"));
    expect(() => applyScreenEdits(legacy, patchMarkup("Untouched"))).toThrow("outside circle");
    function patchMarkup(before: string) {
      return { edits: [{ path: "markup", before, after: "Send" }] };
    }
  });

  it("rejects a rebuild, ambiguous anchor, stale base or unrelated change", () => {
    for (const result of [{ screens: [] }, patch(code), patch("button"), patch("Untouched"), patch("Absent")]) {
      expect(() => applyScreenEdits(screen, result)).toThrow();
    }
    expect(() => applyScreenEdits({ ...screen, baseVersionId: "other" }, patch("Save"))).toThrow();
  });
});
