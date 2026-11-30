// @vitest-environment jsdom
import { describe, expect, it } from "vitest";
import { isBoardCanvas } from "./board-canvas";

describe("isBoardCanvas", () => {
  it("is true for Excalidraw's own drawing canvases", () => {
    const canvas = document.createElement("canvas");
    canvas.className = "excalidraw__canvas interactive";
    expect(isBoardCanvas(canvas)).toBe(true);
  });

  it("is false for an icon's canvas inside a button (a click on a Canvas control is not a board click)", () => {
    const button = document.createElement("button");
    button.innerHTML = '<span class="orion-pixel-icon"><canvas aria-hidden="true"></canvas></span>';
    expect(isBoardCanvas(button.querySelector("canvas"))).toBe(false);
  });

  it("is false for non-canvas targets and for no target", () => {
    expect(isBoardCanvas(document.createElement("button"))).toBe(false);
    expect(isBoardCanvas(null)).toBe(false);
  });
});
