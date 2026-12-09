import { transform } from "@babel/standalone";
import { describe, expect, it } from "vitest";
import { snippet } from "./snippets";

function parses(source: string) {
  transform(source, { presets: ["typescript", "react"], filename: "x.tsx" });
}

describe("snippet", () => {
  it("uses Tailwind classes when the project has tailwindcss", () => {
    expect(snippet("text", true)).toBe('<p className="text-base">New text</p>');
    expect(snippet("box", true)).toBe('<div className="min-h-16 rounded-lg border border-dashed p-4" />');
    expect(snippet("image", true)).toBe('<img src="https://placehold.co/600x400" alt="" className="w-full rounded-lg" />');
    expect(snippet("button", true)).toBe('<button type="button" className="rounded-lg bg-black px-4 py-2 text-white">Button</button>');
  });

  it("uses equivalent style objects when it does not", () => {
    expect(snippet("text", false)).toBe('<p style={{ fontSize: "1rem", lineHeight: "1.5rem" }}>New text</p>');
    expect(snippet("box", false)).toBe('<div style={{ minHeight: "4rem", borderRadius: "0.5rem", borderWidth: "1px", borderStyle: "dashed", padding: "1rem" }} />');
    expect(snippet("image", false)).toBe('<img src="https://placehold.co/600x400" alt="" style={{ width: "100%", borderRadius: "0.5rem" }} />');
    expect(snippet("button", false)).toBe('<button type="button" style={{ borderRadius: "0.5rem", backgroundColor: "#000", paddingLeft: "1rem", paddingRight: "1rem", paddingTop: "0.5rem", paddingBottom: "0.5rem", color: "#fff" }}>Button</button>');
  });

  it("parses both versions", () => {
    for (const kind of ["text", "box", "image", "button"] as const) {
      for (const tailwind of [true, false]) {
        expect(() => parses(`export default function Page() { return (${snippet(kind, tailwind)}); }\n`)).not.toThrow();
      }
    }
  });
});
