import { transform } from "@babel/standalone";
import { describe, expect, it } from "vitest";
import type { Failure } from "./edit-session";
import { locateElementAt, type ElementRange } from "./locate-element";
import { snippet } from "./snippets";
import { insertElement, moveElement, removeElement } from "./structure";

function parses(source: string) {
  transform(source, { presets: ["typescript", "react"], filename: "x.tsx" });
}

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
  if (typeof result !== "string") throw new Error(result);
  parses(result);
  return result;
}

const LIST = [
  "export default function Page() {",
  "  return (",
  "    <ul>",
  "      <li>A</li>",
  "      <li>B</li>",
  "      <li>C</li>",
  "    </ul>",
  "  );",
  "}",
  "",
].join("\n");

const MAPPED = [
  "export default function Page() {",
  "  const items = [\"a\"];",
  "  return (",
  "    <ul>",
  "      {items.map((item) => (",
  "        <li key={item}>{item}</li>",
  "      ))}",
  "    </ul>",
  "  );",
  "}",
  "",
].join("\n");

const SECTION = [
  "export default function Page() {",
  "  return (",
  "    <div>",
  "      <h2>",
  "        Title",
  "      </h2>",
  "      <p>Hi</p>",
  "    </div>",
  "  );",
  "}",
  "",
].join("\n");

const NESTED = [
  "export default function Page() {",
  "  return (",
  "    <div>",
  "      <h2>",
  "        Title",
  "      </h2>",
  "      <section>",
  "        <p>Hi</p>",
  "      </section>",
  "    </div>",
  "  );",
  "}",
  "",
].join("\n");

const PARENT = [
  "export default function Page() {",
  "  return (",
  "    <div>",
  "      <section>",
  "        <p>Hi</p>",
  "      </section>",
  "    </div>",
  "  );",
  "}",
  "",
].join("\n");

const MAIN = [
  "export default function Page() {",
  "  return (",
  "    <main>",
  "      <h1>Hi</h1>",
  "      <footer>End</footer>",
  "    </main>",
  "  );",
  "}",
  "",
].join("\n");

describe("removeElement", () => {
  it("removes a middle li and keeps the siblings", () => {
    const result = changed(removeElement(LIST, element(LIST, "<li>B</li>")));
    expect(result).toBe([
      "export default function Page() {",
      "  return (",
      "    <ul>",
      "      <li>A</li>",
      "      <li>C</li>",
      "    </ul>",
      "  );",
      "}",
      "",
    ].join("\n"));
  });

  it("refuses an element inside items.map(...)", () => {
    expect(removeElement(MAPPED, element(MAPPED, "<li key={item}>{item}</li>"))).toBe("not-literal");
  });

  it("refuses an element inside {cond && ...} or a returned expression", () => {
    const source = [
      "export default function Page() {",
      "  const cond = true;",
      "  return (",
      "    <div>",
      "      {cond && <span>No</span>}",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n");
    expect(removeElement(source, element(source, "<span>No</span>"))).toBe("not-literal");
    expect(removeElement(source, element(source, "<div>"))).toBe("not-literal");
  });

  it("leaves the parent's tags on their own lines when it was the only child", () => {
    const indented = [
      "export default function Page() {",
      "  return (",
      "    <div>",
      "      <p>Hi</p>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n");
    expect(changed(removeElement(indented, element(indented, "<p>Hi</p>")))).toBe([
      "export default function Page() {",
      "  return (",
      "    <div>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n"));

    const inline = [
      "export default function Page() {",
      "  return (",
      "    <div><p>Hi</p></div>",
      "  );",
      "}",
      "",
    ].join("\n");
    expect(changed(removeElement(inline, element(inline, "<p>Hi</p>")))).toBe([
      "export default function Page() {",
      "  return (",
      "    <div>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n"));
  });

  it("removes a child of a fragment", () => {
    const source = [
      "export default function Page() {",
      "  return (",
      "    <>",
      "      <p>A</p>",
      "      <p>B</p>",
      "    </>",
      "  );",
      "}",
      "",
    ].join("\n");
    expect(changed(removeElement(source, element(source, "<p>A</p>")))).toBe([
      "export default function Page() {",
      "  return (",
      "    <>",
      "      <p>B</p>",
      "    </>",
      "  );",
      "}",
      "",
    ].join("\n"));
  });
});

describe("moveElement", () => {
  it("moves an h2 to after a p in the same parent", () => {
    const result = changed(moveElement(SECTION, element(SECTION, "<h2>"), element(SECTION, "<p>Hi</p>"), "after"));
    expect(result).toBe([
      "export default function Page() {",
      "  return (",
      "    <div>",
      "      <p>Hi</p>",
      "      <h2>",
      "        Title",
      "      </h2>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n"));
  });

  it("moves an h2 inside-end of a section and re-indents it", () => {
    const result = changed(moveElement(NESTED, element(NESTED, "<h2>"), element(NESTED, "<section>"), "inside-end"));
    expect(result).toBe([
      "export default function Page() {",
      "  return (",
      "    <div>",
      "      <section>",
      "        <p>Hi</p>",
      "        <h2>",
      "          Title",
      "        </h2>",
      "      </section>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n"));
  });

  it("moves an element before a sibling and to the inside-start", () => {
    const source = [
      "export default function Page() {",
      "  return (",
      "    <div>",
      "      <section>",
      "        <p>Hi</p>",
      "      </section>",
      "      <h2>Title</h2>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n");
    expect(changed(moveElement(source, element(source, "<h2>Title</h2>"), element(source, "<section>"), "before"))).toBe([
      "export default function Page() {",
      "  return (",
      "    <div>",
      "      <h2>Title</h2>",
      "      <section>",
      "        <p>Hi</p>",
      "      </section>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n"));
    expect(changed(moveElement(source, element(source, "<h2>Title</h2>"), element(source, "<section>"), "inside-start"))).toBe([
      "export default function Page() {",
      "  return (",
      "    <div>",
      "      <section>",
      "        <h2>Title</h2>",
      "        <p>Hi</p>",
      "      </section>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n"));
  });

  it("refuses moving a parent into its child", () => {
    expect(moveElement(PARENT, element(PARENT, "<section>"), element(PARENT, "<p>Hi</p>"), "inside-end")).toBe("not-literal");
    expect(moveElement(PARENT, element(PARENT, "<section>"), element(PARENT, "<section>"), "inside-start")).toBe("not-literal");
  });

  it("refuses a move into a self-closing element and out of a returned expression", () => {
    const source = [
      "export default function Page() {",
      "  return (",
      "    <div>",
      "      <img src=\"x\" alt=\"\" />",
      "      <p>Hi</p>",
      "    </div>",
      "  );",
      "}",
      "",
    ].join("\n");
    expect(moveElement(source, element(source, "<p>Hi</p>"), element(source, "<img"), "inside-end")).toBe("not-literal");
    expect(moveElement(source, element(source, "<div>"), element(source, "<p>Hi</p>"), "after")).toBe("not-literal");
  });
});

describe("insertElement", () => {
  it("inserts each snippet after an element and at inside-end", () => {
    const h1 = element(MAIN, "<h1>Hi</h1>");
    const main = element(MAIN, "<main>");
    for (const kind of ["text", "box", "image", "button"] as const) {
      const block = snippet(kind, true);
      const after = changed(insertElement(MAIN, h1, block, "after"));
      expect(after).toBe([
        "export default function Page() {",
        "  return (",
        "    <main>",
        "      <h1>Hi</h1>",
        `      ${block}`,
        "      <footer>End</footer>",
        "    </main>",
        "  );",
        "}",
        "",
      ].join("\n"));
      const inside = changed(insertElement(MAIN, main, block, "inside-end"));
      expect(inside).toBe([
        "export default function Page() {",
        "  return (",
        "    <main>",
        "      <h1>Hi</h1>",
        "      <footer>End</footer>",
        `      ${block}`,
        "    </main>",
        "  );",
        "}",
        "",
      ].join("\n"));
    }
  });

  it("inserts inside an empty element and refuses a self-closing target", () => {
    const source = [
      "export default function Page() {",
      "  return (",
      "    <section>",
      "    </section>",
      "  );",
      "}",
      "",
    ].join("\n");
    const block = snippet("text", false);
    expect(changed(insertElement(source, element(source, "<section>"), block, "inside-end"))).toBe([
      "export default function Page() {",
      "  return (",
      "    <section>",
      `      ${block}`,
      "    </section>",
      "  );",
      "}",
      "",
    ].join("\n"));

    const image = [
      "export default function Page() {",
      "  return (",
      "    <img src=\"x\" alt=\"\" />",
      "  );",
      "}",
      "",
    ].join("\n");
    expect(insertElement(image, element(image, "<img"), block, "inside-end")).toBe("not-literal");
  });

  it("refuses inserting after an element that is not in literal markup", () => {
    const block = snippet("button", true);
    expect(insertElement(MAPPED, element(MAPPED, "<li key={item}>{item}</li>"), block, "after")).toBe("not-literal");
    const inside = changed(insertElement(MAPPED, element(MAPPED, "<li key={item}>{item}</li>"), block, "inside-end"));
    expect(inside).toContain(block);
  });
});
