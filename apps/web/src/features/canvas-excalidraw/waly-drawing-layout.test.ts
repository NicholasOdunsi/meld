import { expect, it } from "vitest";
import { WalyDrawingResultSchema } from "@meld/contracts";
import { drawingSkeleton, drawingPosition, walyDrawingAnchor } from "./waly-drawing-layout";

const drawing = WalyDrawingResultSchema.parse({
  title: "Sign up",
  nodes: [
    { id: "form", label: "Fill out the form", shape: "box", column: 0, row: 0 },
    { id: "check", label: "Email valid?", shape: "decision", column: 1, row: 0 },
    { id: "done", label: "Account created", shape: "terminal", column: 2, row: 0 },
    { id: "help", label: "Use a work email", shape: "note", column: 0, row: 1 },
  ],
  edges: [
    { from: "form", to: "check", label: null },
    { from: "check", to: "done", label: "Yes" },
  ],
});

it("rejects ambiguous positions, duplicate ids, and broken arrows", () => {
  expect(WalyDrawingResultSchema.safeParse({ ...drawing, nodes: [...drawing.nodes, drawing.nodes[0]] }).success).toBe(false);
  expect(WalyDrawingResultSchema.safeParse({
    ...drawing, nodes: [...drawing.nodes, { ...drawing.nodes[0], id: "duplicate_position" }],
  }).success).toBe(false);
  expect(WalyDrawingResultSchema.safeParse({
    ...drawing, edges: [{ from: "form", to: "missing", label: null }],
  }).success).toBe(false);
});

it("prefers the requested open space, then the nearest clear edge", () => {
  const occupied = [[0, 0, 320, 240] as const];
  expect(drawingPosition({ x: 480, y: 20 }, 150, 90, occupied)).toEqual({ x: 480, y: 20 });
  expect(drawingPosition({ x: 10, y: 185 }, 150, 90, occupied)).toEqual({ x: 10, y: 320 });
});

it("uses stable ids to attach editable arrows to their shapes", () => {
  const elements = drawingSkeleton("new", drawing);
  expect(elements[0]).toMatchObject({ id: walyDrawingAnchor("new"), type: "text" });
  expect(elements.find((element) => element.type === "diamond")).toMatchObject({ id: "waly-new:node:check" });
  expect(elements.find((element) => element.type === "arrow")).toMatchObject({
    start: { id: "waly-new:node:form" }, end: { id: "waly-new:node:check" },
  });
});
