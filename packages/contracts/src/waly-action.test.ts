import { describe, expect, it } from "vitest";
import { WalyActionResultSchema, WalyActionSchema } from "./waly-action";

const color = { kind: "color", value: "#ef4444" };
const move = { kind: "move", position: "after" };
const insert = { kind: "insert", snippet: "button", position: "inside-end" };
const remove = { kind: "remove" };

describe("Waly action contract", () => {
  it("names edit_element", () => {
    expect(WalyActionSchema.options).toContain("edit_element");
    expect(WalyActionSchema.options).toContain("board");
    expect(WalyActionSchema.options).toContain("variations");
    expect(WalyActionSchema.options).toContain("create_screen");
    expect(WalyActionSchema.options).not.toContain("prototype");
  });

  it("accepts an edit only on edit_element, with the fields that kind needs", () => {
    expect(WalyActionResultSchema.parse({ action: "edit_element", confidence: 0.91, edit: color }).edit).toEqual(color);
    expect(WalyActionResultSchema.parse({ action: "edit_element", confidence: 0.8, edit: move }).edit).toEqual(move);
    expect(WalyActionResultSchema.parse({ action: "edit_element", confidence: 0.8, edit: insert }).edit).toEqual(insert);
    expect(WalyActionResultSchema.parse({ action: "edit_element", confidence: 1, edit: remove }).edit).toEqual(remove);
    expect(WalyActionResultSchema.parse({
      action: "edit_element",
      confidence: 0.5,
      edit: { kind: "text", value: "Hello" },
    }).edit).toEqual({ kind: "text", value: "Hello" });
    expect(WalyActionResultSchema.parse({
      action: "edit_element",
      confidence: 0.5,
      edit: { kind: "fontSize", value: "16" },
    }).edit?.kind).toBe("fontSize");
    expect(WalyActionResultSchema.parse({
      action: "edit_element",
      confidence: 0.5,
      edit: { kind: "addClasses", value: "bg-red-500" },
    }).edit?.value).toBe("bg-red-500");
    expect(WalyActionResultSchema.parse({
      action: "edit_element",
      confidence: 0.5,
      edit: { kind: "removeClasses", value: "px-2" },
    }).edit?.kind).toBe("removeClasses");
    expect(WalyActionResultSchema.parse({
      action: "edit_element",
      confidence: 0.5,
      edit: { kind: "backgroundColor", value: "#ffffff" },
    }).edit?.kind).toBe("backgroundColor");
    expect(WalyActionResultSchema.parse({
      action: "edit_element",
      confidence: 0.5,
      edit: { kind: "insert", snippet: "text" },
    }).edit).toEqual({ kind: "insert", snippet: "text" });
    expect(WalyActionResultSchema.parse({
      action: "draw",
      confidence: 0.9,
      edit: null,
    }).edit).toBeNull();
    expect(WalyActionResultSchema.parse({ action: "create_screen", title: "Settings", confidence: 0.9 }).action).toBe("create_screen");
    expect(WalyActionResultSchema.parse({
      action: "board",
      title: "Design system",
      brief: "Show the colours and fonts.",
      confidence: 0.94,
    })).toMatchObject({ action: "board", title: "Design system", brief: "Show the colours and fonts." });
  });

  it("rejects an edit that is missing, unexpected, or incomplete", () => {
    const invalid = [
      { action: "edit_element", confidence: 0.9 },
      { action: "edit_element", confidence: 0.9, edit: null },
      { action: "edit_element", confidence: 0.9, edit: { kind: "color" } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "color", value: null } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "text", value: "x".repeat(201) } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "move" } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "move", position: "beside" } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "insert" } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "insert", snippet: "card" } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "fontSize" } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "addClasses" } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "removeClasses", value: null } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "backgroundColor" } },
      { action: "edit_element", confidence: 0.9, edit: { kind: "remove", extra: true } },
      { action: "create_screen", confidence: 0.9, edit: remove },
      { action: "board", confidence: 0.9 },
      { action: "board", confidence: 0.9, brief: null },
      { action: "board", confidence: 0.9, brief: "   " },
      { action: "board", title: "Mood", confidence: 0.9, brief: "x".repeat(1001) },
      { action: "create_screen", confidence: 0.9, brief: "A mood board" },
      { action: "variations", confidence: 0.9 },
      { action: "write_doc", confidence: 0.9, requestType: "create_screen" },
      { action: "draw", confidence: 0.9, brief: "A journey map" },
      { action: "draw", confidence: 0.9, edit: color },
      { action: "answer", confidence: 0.9, edit: remove },
      { action: "site_to_canvas", confidence: 0.9, edit: { kind: "remove" } },
    ];
    for (const value of invalid) {
      expect(WalyActionResultSchema.safeParse(value).success, JSON.stringify(value)).toBe(false);
    }
  });
});
