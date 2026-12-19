import { describe, expect, it } from "vitest";
import { screenElementRange } from "./screen-element-range";

describe("circle element source offsets", () => {
  it("maps normalized WebKit HTML to authored code inside a document or fragment", () => {
    const button = "<BUTTON class='save'>Save &amp; exit</BUTTON>";
    const snippet = '<button class="save">Save &amp; exit</button>';
    for (const fragment of [true, false]) {
      const source = fragment ? button : `<html><body>🥇${button}</body></html>`;
      const range = screenElementRange(source, snippet, [0], fragment);
      expect(source.slice(range?.start, range?.end)).toBe(button);
    }
  });

  it("uses the body path for duplicate controls and refuses ambiguous legacy matches", () => {
    const button = "<button>Save</button>";
    const source = button.repeat(2);
    expect(screenElementRange(source, button, [1], false)?.start).toBe(button.length);
    expect(screenElementRange(source, button, [1], true)).toBeNull();
    expect(screenElementRange(source, "<button>Missing</button>", [1], false)).toBeNull();
  });
});
