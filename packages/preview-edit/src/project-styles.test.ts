import { describe, expect, it } from "vitest";
import type { Failure } from "./edit-session";
import { locateElementAt, type ElementRange } from "./locate-element";
import { parseTokens, readClasses, replaceToken, TOKEN_FILES, writeClasses } from "./project-styles";

function element(source: string, needle: string): ElementRange {
  const start = source.indexOf(needle);
  if (!needle.startsWith("<") || start < 0) throw new Error(`missing ${needle}`);
  const line = source.slice(0, start).split("\n").length;
  const column = start - source.lastIndexOf("\n", Math.max(0, start - 1));
  const range = locateElementAt(source, "x.tsx", line, column);
  if (!range) throw new Error(`not an element: ${needle}`);
  return range;
}

function changed(result: string | Failure): string {
  if (typeof result !== "string" || result === "not-found" || result === "not-literal" || result === "too-large" || result === "outside-root" || result === "conflict") {
    throw new Error(String(result));
  }
  return result;
}

const LITERALS = [
  "export default function Page() {",
  "  const on = true;",
  "  return (",
  "    <section>",
  "      <h1 className=\"text-base   font-bold\">A</h1>",
  "      <h2 className={`flex gap-2`}>B</h2>",
  "      <h3 className={`",
  "        flex",
  "        gap-2",
  "      `}>C</h3>",
  "      <button className={cn(\"px-2\", \"py-1\")}>D</button>",
  "      <a className={styles.card}>E</a>",
  "      <em className={`px-2 ${on}`}>F</em>",
  "      <ul>{items.map((item) => <li className=\"item\">{item}</li>)}</ul>",
  "      <strong>G</strong>",
  "    </section>",
  "  );",
  "}",
  "",
].join("\n");

describe("classes", () => {
  it("reads a string or template literal and refuses cn(), a variable, or a template with ${}", () => {
    expect(readClasses(LITERALS, element(LITERALS, "<h1"))).toEqual({ ok: true, classes: ["text-base", "font-bold"] });
    expect(readClasses(LITERALS, element(LITERALS, "<h2"))).toEqual({ ok: true, classes: ["flex", "gap-2"] });
    expect(readClasses(LITERALS, element(LITERALS, "<h3"))).toEqual({ ok: true, classes: ["flex", "gap-2"] });
    expect(readClasses(LITERALS, element(LITERALS, "<button"))).toEqual({ ok: false, reason: "not-literal" });
    expect(readClasses(LITERALS, element(LITERALS, "<a"))).toEqual({ ok: false, reason: "not-literal" });
    expect(readClasses(LITERALS, element(LITERALS, "<em"))).toEqual({ ok: false, reason: "not-literal" });
    expect(readClasses(LITERALS, element(LITERALS, "<li"))).toEqual({ ok: true, classes: ["item"] });
    expect(readClasses(LITERALS, element(LITERALS, "<strong"))).toEqual({ ok: true, classes: [] });
  });

  it("round-trips classes in the owner's order and keeps the literal form", () => {
    const quoted = [
      "export default function Page() {",
      "  return <p className=\"b a\">Hi</p>;",
      "}",
      "",
    ].join("\n");
    const quotedRange = element(quoted, "<p");
    const quotedNext = changed(writeClasses(quoted, quotedRange, ["z", "a", "z"]));
    expect(quotedNext).toBe(quoted.replace('className="b a"', 'className="z a z"'));
    expect(readClasses(quotedNext, element(quotedNext, "<p"))).toEqual({ ok: true, classes: ["z", "a", "z"] });
    expect(changed(writeClasses(quoted, quotedRange, []))).toBe(quoted.replace('className="b a"', 'className=""'));

    const single = [
      "export default function Page() {",
      "  return <p className='b a'>Hi</p>;",
      "}",
      "",
    ].join("\n");
    expect(changed(writeClasses(single, element(single, "<p"), ["z", "a", "z"]))).toBe(single.replace("className='b a'", "className='z a z'"));

    const template = [
      "export default function Page() {",
      "  return <p className={`flex gap-2`}>Hi</p>;",
      "}",
      "",
    ].join("\n");
    const templateNext = changed(writeClasses(template, element(template, "<p"), ["z", "a", "z"]));
    expect(templateNext).toBe(template.replace("className={`flex gap-2`}", "className={`z a z`}"));
    expect(templateNext).not.toContain('className="');
    expect(readClasses(templateNext, element(templateNext, "<p"))).toEqual({ ok: true, classes: ["z", "a", "z"] });

    const expression = [
      "export default function Page() {",
      "  return <p className={\"b a\"}>Hi</p>;",
      "}",
      "",
    ].join("\n");
    expect(changed(writeClasses(expression, element(expression, "<p"), ["z", "a", "z"]))).toBe(expression.replace('className={"b a"}', 'className={"z a z"}'));

    const computed = [
      "export default function Page() {",
      "  return <p className={cn(\"a\", \"b\")}>Hi</p>;",
      "}",
      "",
    ].join("\n");
    expect(writeClasses(computed, element(computed, "<p"), ["z"])).toBe("not-literal");
  });

  it("adds className when the element has none", () => {
    const open = [
      "export default function Page() {",
      "  return <p>Hi</p>;",
      "}",
      "",
    ].join("\n");
    const opened = changed(writeClasses(open, element(open, "<p"), ["a", "b"]));
    expect(opened).toBe(open.replace("<p>", '<p className="a b">'));
    expect(readClasses(opened, element(opened, "<p"))).toEqual({ ok: true, classes: ["a", "b"] });

    const image = [
      "export default function Page() {",
      "  return <img alt=\"\" />;",
      "}",
      "",
    ].join("\n");
    expect(changed(writeClasses(image, element(image, "<img"), ["shot"]))).toBe(image.replace('<img alt="" />', '<img alt="" className="shot" />'));
  });
});

const TOKENS = [
  "--loose: #111;",
  ":root .child {",
  "  --nope-root: #111;",
  "}",
  ".dark .card {",
  "  --nope-dark: #000;",
  "}",
  ":root, .dark {",
  "  --shared: #123;",
  "}",
  "@layer base {",
  "  :root {",
  "    --background: #fff;",
  "    --font-sans: Inter;",
  "    .nested {",
  "      --skip: 1px;",
  "    }",
  "  }",
  "  .dark {",
  "    --background: #000;",
  "    --font-sans: Georgia;",
  "  }",
  "}",
  "@theme inline {",
  "  --color-primary: oklch(0.6 0.2 30);",
  "  --radius: 0.5rem;",
  "}",
  "@theme {",
  "  --font-display: Satoshi, sans-serif;",
  "}",
  "@theme reference {",
  "  --ignored: 4px;",
  "}",
  "",
].join("\n");

describe("tokens", () => {
  it("keeps the stylesheet candidate order", () => {
    expect([...TOKEN_FILES]).toEqual([
      "app/globals.css",
      "src/app/globals.css",
      "src/index.css",
      "src/styles/globals.css",
      "styles/globals.css",
    ]);
  });

  it("reads tokens from :root, .dark, and @theme inline", () => {
    const file = "app/globals.css";
    expect(parseTokens(TOKENS, file)).toEqual([
      { name: "--background", value: "#fff", kind: "colour", file },
      { name: "--font-sans", value: "Inter", kind: "font", file },
      { name: "--background (dark)", value: "#000", kind: "colour", file },
      { name: "--font-sans (dark)", value: "Georgia", kind: "font", file },
      { name: "--color-primary", value: "oklch(0.6 0.2 30)", kind: "colour", file },
      { name: "--radius", value: "0.5rem", kind: "other", file },
      { name: "--font-display", value: "Satoshi, sans-serif", kind: "font", file },
    ]);
  });

  it("classifies hex, rgb(a), hsl(a), oklch, and names", () => {
    const css = [
      ":root {",
      "  --swatch: #abc;",
      "  --swatch4: #abcd;",
      "  --wide: #aabbcc;",
      "  --alpha: #aabbccdd;",
      "  --short: #ab;",
      "  --mix: rgb(1, 2, 3);",
      "  --fade: rgba(1, 2, 3, 0.5);",
      "  --caps: RGB(0 0 0);",
      "  --hue: hsl(10 20% 30%);",
      "  --huea: hsla(10, 20%, 30%, .5);",
      "  --ok: oklch(0.7 0.1 180 / 0.5);",
      "  --accent: 12 20 40;",
      "  --background: 0 0% 100%;",
      "  --colour: blue;",
      "  --font-sans: Inter;",
      "  --font-swatch: #111;",
      "  --font-color: 16px;",
      "  --radius: 0.5rem;",
      "  --ink: red;",
      "}",
      "",
    ].join("\n");
    const file = "src/index.css";
    expect(parseTokens(css, file)).toEqual([
      { name: "--swatch", value: "#abc", kind: "colour", file },
      { name: "--swatch4", value: "#abcd", kind: "colour", file },
      { name: "--wide", value: "#aabbcc", kind: "colour", file },
      { name: "--alpha", value: "#aabbccdd", kind: "colour", file },
      { name: "--short", value: "#ab", kind: "other", file },
      { name: "--mix", value: "rgb(1, 2, 3)", kind: "colour", file },
      { name: "--fade", value: "rgba(1, 2, 3, 0.5)", kind: "colour", file },
      { name: "--caps", value: "RGB(0 0 0)", kind: "colour", file },
      { name: "--hue", value: "hsl(10 20% 30%)", kind: "colour", file },
      { name: "--huea", value: "hsla(10, 20%, 30%, .5)", kind: "colour", file },
      { name: "--ok", value: "oklch(0.7 0.1 180 / 0.5)", kind: "colour", file },
      { name: "--accent", value: "12 20 40", kind: "colour", file },
      { name: "--background", value: "0 0% 100%", kind: "colour", file },
      { name: "--colour", value: "blue", kind: "colour", file },
      { name: "--font-sans", value: "Inter", kind: "font", file },
      { name: "--font-swatch", value: "#111", kind: "colour", file },
      { name: "--font-color", value: "16px", kind: "colour", file },
      { name: "--radius", value: "0.5rem", kind: "other", file },
      { name: "--ink", value: "red", kind: "other", file },
    ]);
  });

  it("changes only the first declaration's line", () => {
    const css = [
      "/* brand */",
      ":root {",
      "  --color-primary: #111;",
      "  --color-accent: rgb(1, 2, 3);",
      "}",
      ".dark {",
      "  --color-primary: #000;",
      "}",
      "@theme inline {",
      "  --color-primary: oklch(0.2 0.1 20);",
      "  --radius: 0.5rem;",
      "}",
      ".card { --color-primary: red; }",
      "",
    ].join("\n");
    const next = replaceToken(css, "--color-primary", "#abc");
    expect(next).not.toBeNull();
    const before = css.split("\n");
    const after = next!.split("\n");
    const changedLines = before.flatMap((line, index) => line === after[index] ? [] : [index]);
    expect(changedLines).toEqual([2]);
    expect(after[2]).toBe("  --color-primary: #abc;");
    expect(after).toHaveLength(before.length);

    const themeOnly = "@theme inline {\n  --radius: 0.5rem;\n  --color-primary: #111;\n}\n";
    expect(replaceToken(themeOnly, "--color-primary", "#abc")).toBe("@theme inline {\n  --radius: 0.5rem;\n  --color-primary: #abc;\n}\n");
    expect(replaceToken(".card { --color-primary: red; }\n", "--color-primary", "#abc")).toBeNull();
    expect(replaceToken(":root {\n  .nested { --color-primary: #111; }\n}\n", "--color-primary", "#abc")).toBeNull();
    expect(replaceToken(".dark {\n  --color-primary: #000 !important;\n}\n", "--color-primary", "#123")).toBe(".dark {\n  --color-primary: #123 !important;\n}\n");
  });

  it("returns nothing for a stylesheet that does not parse", () => {
    expect(parseTokens("a {", "app/globals.css")).toEqual([]);
    expect(replaceToken("a {", "--color", "#fff")).toBeNull();
  });
});
