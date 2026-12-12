// @vitest-environment jsdom
import { describe, expect, it } from "vitest";
import { COMPUTED_KEYS, canEditText, changedSize, describeElement, elementAt, elementsIn, isPickable, pageTree, pathTo, readComputed } from "./overlay-core";

function page(html: string): Element {
  document.body.innerHTML = html;
  return document.body;
}

describe("isPickable", () => {
  it("accepts content elements and rejects the document shell, scripts and styles", () => {
    page("<main><h1>Hi</h1><script></script><style></style></main>");
    expect(isPickable(document.querySelector("h1")!)).toBe(true);
    expect(isPickable(document.body)).toBe(false);
    expect(isPickable(document.documentElement)).toBe(false);
    expect(isPickable(document.querySelector("script")!)).toBe(false);
    expect(isPickable(document.querySelector("style")!)).toBe(false);
  });
});

describe("readComputed", () => {
  it("returns every key as a short string", () => {
    page('<p style="color: rgb(1, 2, 3); font-size: 20px; padding: 4px 8px 4px 8px">x</p>');
    const computed = readComputed(document.querySelector("p")!, window);
    expect(Object.keys(computed).sort()).toEqual([...COMPUTED_KEYS].sort());
    expect(computed.color).toBe("rgb(1, 2, 3)");
    expect(computed.fontSize).toBe("20px");
    // The panel only accepts short values (the shorthand padding is cut to its first value).
    expect(computed.padding.length).toBeLessThanOrEqual(12);
    expect(computed.padding).toBe("4px");
  });
});

describe("describeElement", () => {
  it("returns tag, text, bounded html and computed styles", () => {
    page(`<p class="a">${"x".repeat(2000)}</p>`);
    const info = describeElement(document.querySelector("p")!, window);
    expect(info.tag).toBe("p");
    expect(info.text.length).toBeLessThanOrEqual(200);
    expect(info.html.length).toBeLessThanOrEqual(600);
    expect(info.html.startsWith('<p class="a">')).toBe(true);
  });
});

describe("pathTo / elementAt", () => {
  it("round trips through element indexes", () => {
    const root = page("<main><div></div><div><span></span><b id='t'></b></div></main>");
    const target = document.getElementById("t")!;
    const path = pathTo(target, root);
    expect(path).toEqual([0, 1, 1]);
    expect(elementAt(root, path)).toBe(target);
    expect(elementAt(root, [0, 9])).toBeNull();
  });
});

describe("canEditText", () => {
  it("allows text-only elements and refuses elements with child elements", () => {
    page("<p id='a'>plain</p><p id='b'>some <b>bold</b> text</p>");
    expect(canEditText(document.getElementById("a")!)).toBe(true);
    expect(canEditText(document.getElementById("b")!)).toBe(false);
  });
});

describe("pageTree", () => {
  it("walks pickable elements depth-first", () => {
    const root = page('<main><h1>Hi</h1><section aria-label="Plans"><div class="card">A</div><script></script></section></main>');
    const nodes = pageTree(root, window);
    expect(nodes).toHaveLength(4);
    expect(nodes.map((node) => node.label)).toEqual(["", "Hi", "Plans", "A"]);
    expect(nodes.map((node) => node.path)).toEqual([[0], [0, 0], [0, 1], [0, 1, 0]]);
    expect(nodes.map((node) => node.tag)).toEqual(["main", "h1", "section", "div"]);
    expect(nodes.map((node) => node.depth)).toEqual([0, 1, 1, 2]);
    expect(nodes[0]?.children).toBe(2);
    expect(nodes[2]?.children).toBe(1);
    for (const node of nodes) expect(elementAt(root, node.path)?.tagName.toLowerCase()).toBe(node.tag);
  });

  it("respects the node limit in depth-first order", () => {
    const root = page(`<main>${"<p>x</p>".repeat(801)}</main>`);
    expect(pageTree(root, window, 3).map((node) => node.tag)).toEqual(["main", "p", "p"]);
    expect(pageTree(root, window)).toHaveLength(800);
    expect(pageTree(root, window, 0)).toEqual([]);
  });

  it("stops at depth 14", () => {
    const root = page("<div></div>");
    let parent = root.firstElementChild;
    expect(parent).not.toBeNull();
    for (let i = 0; i < 20 && parent; i += 1) {
      const child = document.createElement("div");
      parent.appendChild(child);
      parent = child;
    }
    const nodes = pageTree(root, window);
    expect(nodes).toHaveLength(15);
    expect(nodes[0]?.depth).toBe(0);
    expect(nodes.at(-1)?.depth).toBe(14);
    expect(nodes.at(-1)?.path).toHaveLength(15);
  });

  it("labels from aria-label, own text, id, then the first class, and skips non-content nodes", () => {
    const root = page([
      "<div>",
      '<p aria-label="  Named  ">inside</p>',
      `<p>${"x".repeat(50)}</p>`,
      '<p id="only"></p>',
      '<p class="card extra"></p>',
      "<p>   </p>",
      '<div class="orion-card">Keep</div>',
      "<link><meta>",
      "<noscript><div>No</div></noscript>",
      "<template><span>Hidden</span></template>",
      '<div id="orion-hover"><span>Overlay</span></div>',
      "<orion-badge>Badge</orion-badge>",
      "<style></style><script></script>",
      "</div>",
    ].join(""));
    const nodes = pageTree(root, window);
    expect(nodes.map((node) => node.label)).toEqual(["", "Named", "x".repeat(40), "#only", "card", "", "Keep"]);
    expect(nodes.map((node) => node.tag)).toEqual(["div", "p", "p", "p", "p", "p", "div"]);
    expect(nodes.some((node) => node.tag === "script" || node.tag === "template" || node.tag === "span" || node.tag === "orion-badge")).toBe(false);
    expect(nodes[0]?.children).toBe(6);
  });
});

function layout(id: string, x: number, y: number, width: number, height: number) {
  const el = document.getElementById(id);
  if (!el) throw new Error(id);
  el.getBoundingClientRect = () => new DOMRect(x, y, width, height);
}

describe("elementsIn", () => {
  it("keeps elements that are at least half covered and puts the smallest first", () => {
    const root = page('<main id="main"><section id="card"><button id="go">Go</button><em id="tiny">!</em></section><p id="side">Side</p><script id="code"></script></main>');
    layout("main", 0, 0, 400, 300);
    layout("card", 0, 0, 200, 150);
    layout("go", 10, 10, 60, 24);
    layout("tiny", 12, 12, 8, 8);
    layout("side", 300, 10, 40, 20);
    layout("code", 0, 0, 10, 10);
    const hits = elementsIn(root, window, { x: 0, y: 0, width: 100, height: 80 });
    expect(hits.map((hit) => elementAt(root, hit.path)?.id)).toEqual(["tiny", "go"]);
    expect(hits.map((hit) => hit.tag)).toEqual(["em", "button"]);
    expect(hits.map((hit) => hit.label)).toEqual(["!", "Go"]);
    expect(hits[0]?.coverage).toBeCloseTo(64 / 8000, 5);
    expect(hits[1]?.coverage).toBeCloseTo(1440 / 8000, 5);
    expect(hits[0]?.path).toEqual(pathTo(document.getElementById("tiny")!, root));
  });

  it("drops an element the circle does not cover by half, even when the circle sits inside it", () => {
    const root = page('<div id="page"></div>');
    layout("page", 0, 0, 100, 100);
    expect(elementsIn(root, window, { x: 0, y: 0, width: 40, height: 40 })).toEqual([]);
  });

  it("keeps an element that is exactly half covered", () => {
    const root = page('<div id="half"></div>');
    layout("half", 0, 0, 40, 20);
    const hits = elementsIn(root, window, { x: 0, y: 0, width: 20, height: 20 });
    expect(hits).toHaveLength(1);
    expect(hits[0]?.coverage).toBeCloseTo(1, 5);
    expect(elementAt(root, hits[0]?.path ?? [])?.id).toBe("half");
  });

  it("returns at most five, and honours a smaller limit", () => {
    const bits = Array.from({ length: 6 }, (_, index) => `<i id="n${index}"></i>`).join("");
    const root = page(`<div id="row">${bits}</div>`);
    for (let index = 0; index < 6; index += 1) layout(`n${index}`, index * 10, 0, 8 + index, 8);
    const rect = { x: 0, y: 0, width: 200, height: 20 };
    expect(elementsIn(root, window, rect).map((hit) => elementAt(root, hit.path)?.id)).toEqual(["n0", "n1", "n2", "n3", "n4"]);
    expect(elementsIn(root, window, rect, 2).map((hit) => elementAt(root, hit.path)?.id)).toEqual(["n0", "n1"]);
    expect(elementsIn(root, window, rect, 0)).toEqual([]);
    expect(elementsIn(root, window, { x: 0, y: 0, width: 0, height: 10 })).toEqual([]);
  });
});

describe("changedSize", () => {
  const start = { width: 200, height: 40 };
  it("reports nothing when the size did not change", () => {
    expect(changedSize("right", start, start)).toBeNull();
    expect(changedSize("corner", start, { ...start })).toBeNull();
  });
  it("reports only the dimension the handle moves and that changed", () => {
    expect(changedSize("right", start, { width: 250, height: 99 })).toEqual({ width: 250 });
    expect(changedSize("bottom", start, { width: 250, height: 60 })).toEqual({ height: 60 });
    expect(changedSize("corner", start, { width: 250, height: 40 })).toEqual({ width: 250 });
    expect(changedSize("corner", start, { width: 250, height: 60 })).toEqual({ width: 250, height: 60 });
  });
});
