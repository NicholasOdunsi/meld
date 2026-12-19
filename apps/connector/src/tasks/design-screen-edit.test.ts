import { describe, expect, it } from "vitest";
import { editPrompt, prepareScreenEdit, shouldUsePatchEdit } from "./design-screen-edit";

const applyScreenEdits = (base: Parameters<typeof prepareScreenEdit>[0], result: unknown) =>
  prepareScreenEdit(base)(result);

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

  it("limits untagged HTML edits to the matching element", () => {
    const html = "<button class='save'>Save</button><p>Untouched</p>";
    const base = {
      ...screen,
      currentVersion: { ...screen.currentVersion, files: { "index.html": html }, entry: "index.html", sourceKind: "html" as const },
      editContext: { circles: [{ elements: [{
        path: [0], snippet: '<button class="save">Save</button>',
        bounds: { x: 1, y: 1, width: 40, height: 20 },
      }] }] },
    };
    const apply = prepareScreenEdit(base);
    const edit = (before: string) => apply({ edits: [{ path: "index.html", before, after: "Send" }] });
    expect(edit("Save").files["index.html"]).toBe(html.replace("Save", "Send"));
    expect(() => edit("Untouched")).toThrow("outside circle");
  });

  it("resolves newly inserted legacy icons only in the replacement", () => {
    const untouched = '<svg data-icon="home"></svg>';
    const apply = prepareScreenEdit({
      ...screen, editContext: null,
      currentVersion: { id: "base", markup: untouched + "<p>Save</p>", styles: "", actions: [] },
    });
    const { files } = apply({ edits: [{ path: "markup", before: "Save", after: '<svg data-icon="check"></svg>' }] });
    expect(files.markup).toContain(untouched);
    expect(files.markup).not.toContain('data-icon="check"');
  });

  it("checks both JSONB storage and formatted text budgets", () => {
    for (const escaped of ["", "\n".repeat(32)]) {
      const files = { "App.tsx": "ab", "theme.css": escaped };
      files["theme.css"] += "x".repeat(262144 - Buffer.byteLength(JSON.stringify(files)) - 1);
      const apply = prepareScreenEdit({
        ...screen, editContext: null, currentVersion: { ...screen.currentVersion, files },
      });
      expect(() => apply(patch("a", "c"))).toThrow("Oversized");
    }
  });

  it("scopes a multi-step request to the current brief", () => {
    const prompt = editPrompt({ ...screen, editContext: {
      circles: [], stepScoped: true, brief: "Rename the save button",
    } });
    expect(prompt).toContain("Perform only the brief for this screen");
    expect(prompt).toContain("Rename the save button");
  });

  it("rejects a rebuild, ambiguous anchor, stale base or unrelated change", () => {
    for (const result of [{ screens: [] }, patch(code), patch("button"), patch("Untouched"), patch("Absent")]) {
      expect(() => applyScreenEdits(screen, result)).toThrow();
    }
    expect(() => applyScreenEdits({ ...screen, baseVersionId: "other" }, patch("Save"))).toThrow();
  });
});

describe("shouldUsePatchEdit", () => {
  const task = (requestType?: string) => ({
    designScreen: screen,
    ...(requestType ? { designRequest: { requestType, variationCount: requestType === "variations" ? 3 : null } } : {}),
  }) as unknown as Parameters<typeof shouldUsePatchEdit>[0];

  it("patches only scoped edits, treating an untyped task as scoped like design_generation_uses_patch", () => {
    expect(shouldUsePatchEdit(task())).toBe(true);
    expect(shouldUsePatchEdit(task("edit_scoped"))).toBe(true);
    for (const type of ["edit_full", "variations", "create_screen", "create_flow"]) {
      expect(shouldUsePatchEdit(task(type))).toBe(false);
    }
  });

  it("never patches without a pinned version", () => {
    expect(shouldUsePatchEdit({ designScreen: { ...screen, currentVersion: null } } as never)).toBe(false);
  });
});
