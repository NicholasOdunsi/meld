// @vitest-environment jsdom
import { describe, expect, it } from "vitest";
import { buildPrototypeDocument } from "./prototype-document";

function render(html: string) {
  // The <body data-meld-start="..."> tag itself (not just its children) is
  // stripped out below, so the attribute the harness reads on init would be
  // lost -- capture it first and re-apply it to the freshly implied <body>.
  const start = html.match(/<body data-meld-start="([^"]*)">/)?.[1];
  document.documentElement.innerHTML = html
    .replace(/^[\s\S]*?<body[^>]*>/, "")
    .replace(/<\/body>[\s\S]*$/, "");
  if (start) document.body.setAttribute("data-meld-start", start);
  // execute the harness <script>
  const scripts = Array.from(document.querySelectorAll("script:not([type])"));
  for (const s of scripts) {
    const fn = new Function(s.textContent ?? "");
    fn();
  }
}

describe("prototype document harness (runtime, jsdom)", () => {
  it("marks the current screen's nav control active and fills the breadcrumb", () => {
    const shell =
      '<nav><a data-meld-action="nav-a">A</a><a data-meld-action="nav-b">B</a></nav>' +
      '<span data-meld-crumb></span><main data-meld-slot></main>';
    const layout = {
      id: "L1",
      shellMarkup: shell,
      shellStyles: "",
      actions: [
        { id: "nav-a", label: "A", targetScreenId: "s1", targetScreenKey: "a" },
        { id: "nav-b", label: "B", targetScreenId: "s2", targetScreenKey: "b" },
      ],
    };
    const base = { styles: "", script: null };
    const html = buildPrototypeDocument({
      startScreenId: "s1",
      tokenCss: "",
      screens: [
        { ...base, id: "s1", name: "Alpha", screenKey: "a", markup: "<p>a</p>", actions: [], layout },
        { ...base, id: "s2", name: "Beta", screenKey: "b", markup: "<p>b</p>", actions: [], layout },
      ],
    });
    render(html);
    const s1 = document.querySelector('[data-meld-screen="s1"]')!;
    // start screen s1: its nav-a (namespaced layout__nav-a) points at s1 → active; crumb = "Alpha"
    expect(s1.querySelector('[data-meld-action="layout__nav-a"]')!.hasAttribute("data-meld-active")).toBe(true);
    expect(s1.querySelector('[data-meld-action="layout__nav-b"]')!.hasAttribute("data-meld-active")).toBe(false);
    expect(s1.querySelector("[data-meld-crumb]")!.textContent).toBe("Alpha");
  });

  it("re-applies active-state and breadcrumb after navigating to a second screen", () => {
    const shell =
      '<nav><a data-meld-action="nav-a">A</a><a data-meld-action="nav-b">B</a></nav>' +
      '<span data-meld-crumb></span><main data-meld-slot></main>';
    const layout = {
      id: "L1",
      shellMarkup: shell,
      shellStyles: "",
      actions: [
        { id: "nav-a", label: "A", targetScreenId: "s1", targetScreenKey: "a" },
        { id: "nav-b", label: "B", targetScreenId: "s2", targetScreenKey: "b" },
      ],
    };
    const base = { styles: "", script: null };
    const html = buildPrototypeDocument({
      startScreenId: "s1",
      tokenCss: "",
      screens: [
        { ...base, id: "s1", name: "Alpha", screenKey: "a", markup: "<p>a</p>", actions: [], layout },
        { ...base, id: "s2", name: "Beta", screenKey: "b", markup: "<p>b</p>", actions: [], layout },
      ],
    });
    render(html);
    const s1 = document.querySelector('[data-meld-screen="s1"]')!;
    const navB = s1.querySelector('[data-meld-action="layout__nav-b"]')! as HTMLElement;
    navB.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));

    const s2 = document.querySelector('[data-meld-screen="s2"]')!;
    expect(s2.querySelector('[data-meld-action="layout__nav-b"]')!.hasAttribute("data-meld-active")).toBe(true);
    expect(s2.querySelector('[data-meld-action="layout__nav-a"]')!.hasAttribute("data-meld-active")).toBe(false);
    expect(s2.querySelector("[data-meld-crumb]")!.textContent).toBe("Beta");

    // Each screen carries its own copy of the shell markup (shared layouts are
    // static per-section markup, not one persistent chrome node), so the
    // active-state gate only rewrites the currently-shown section -- s1's
    // stale attributes from its earlier render are irrelevant while hidden.
    // Navigating back to it must recompute correctly.
    const navA = s2.querySelector('[data-meld-action="layout__nav-a"]')! as HTMLElement;
    navA.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
    expect(s1.querySelector('[data-meld-action="layout__nav-a"]')!.hasAttribute("data-meld-active")).toBe(true);
    expect(s1.querySelector('[data-meld-action="layout__nav-b"]')!.hasAttribute("data-meld-active")).toBe(false);
    expect(s1.querySelector("[data-meld-crumb]")!.textContent).toBe("Alpha");
  });

  it("does not mark a content action active even when its route target equals the current screen", () => {
    const shell =
      '<nav><a data-meld-action="nav-a">A</a></nav>' +
      '<span data-meld-crumb></span><main data-meld-slot></main>';
    const layout = {
      id: "L1",
      shellMarkup: shell,
      shellStyles: "",
      actions: [{ id: "nav-a", label: "A", targetScreenId: "s1", targetScreenKey: "a" }],
    };
    const base = { styles: "", script: null };
    const html = buildPrototypeDocument({
      startScreenId: "s1",
      tokenCss: "",
      screens: [
        {
          ...base,
          id: "s1",
          name: "Alpha",
          screenKey: "a",
          // A content control (self-refresh) whose target is the CURRENT
          // screen -- must never receive data-meld-active; only namespaced
          // layout__ nav controls are in scope for that attribute.
          markup: '<button data-meld-action="refresh">Refresh</button>',
          actions: [{ id: "refresh", label: "Refresh", targetScreenId: "s1" }],
          layout,
        },
      ],
    });
    render(html);
    const s1 = document.querySelector('[data-meld-screen="s1"]')!;
    expect(s1.querySelector('[data-meld-action="refresh"]')!.hasAttribute("data-meld-active")).toBe(false);
    expect(s1.querySelector('[data-meld-action="layout__nav-a"]')!.hasAttribute("data-meld-active")).toBe(true);
  });

  it("does not add active-state or breadcrumb behavior for a standalone (layout: null) screen", () => {
    const base = { styles: "", script: null };
    const html = buildPrototypeDocument({
      startScreenId: "s1",
      tokenCss: "",
      screens: [
        {
          ...base,
          id: "s1",
          name: "Alpha",
          screenKey: "a",
          markup: '<span data-meld-crumb></span><button data-meld-action="go">Go</button>',
          actions: [{ id: "go", label: "Go", targetScreenId: "s1" }],
          layout: null,
        },
      ],
    });
    render(html);
    const s1 = document.querySelector('[data-meld-screen="s1"]')!;
    expect(s1.hasAttribute("data-meld-layout")).toBe(false);
    expect(s1.querySelector('[data-meld-action="go"]')!.hasAttribute("data-meld-active")).toBe(false);
    expect(s1.querySelector("[data-meld-crumb]")!.textContent).toBe("");
  });

  it("tells the host page which screen is showing and its form factor", () => {
    const messages: unknown[] = [];
    const originalParent = window.parent;
    Object.defineProperty(window, "parent", {
      configurable: true,
      value: { postMessage: (data: unknown) => messages.push(data) },
    });
    try {
      const base = { styles: "", script: null, layout: null };
      const html = buildPrototypeDocument({
        startScreenId: "s1",
        tokenCss: "",
        screens: [
          {
            ...base,
            id: "s1",
            name: "Login",
            markup: '<button data-meld-action="go">Go</button>',
            formFactor: "mobile",
            actions: [{ id: "go", label: "Go", targetScreenId: "s2" }],
          },
          { ...base, id: "s2", name: "Home", markup: "<p>home</p>", actions: [] },
        ],
      });
      render(html);
      expect(messages).toEqual([
        { type: "meld:screen", screenId: "s1", formFactor: "mobile" },
      ]);
      (document.querySelector('[data-meld-action="go"]') as HTMLElement).click();
      // Earlier tests' harnesses keep their click listeners on the shared
      // jsdom document, so assert presence rather than position.
      expect(messages).toContainEqual({
        type: "meld:screen",
        screenId: "s2",
        formFactor: "desktop",
      });
    } finally {
      Object.defineProperty(window, "parent", {
        configurable: true,
        value: originalParent,
      });
    }
  });

  it("asks the host for a screen that isn't in this document by its key", () => {
    const messages: unknown[] = [];
    const originalParent = window.parent;
    Object.defineProperty(window, "parent", {
      configurable: true,
      value: { postMessage: (data: unknown) => messages.push(data) },
    });
    try {
      const base = { styles: "", script: null, layout: null };
      const html = buildPrototypeDocument({
        startScreenId: "g1",
        tokenCss: "",
        screens: [
          {
            ...base,
            id: "g1",
            name: "Welcome",
            markup: '<button data-meld-action="to-signup">Get started</button><button data-meld-action="to-nowhere">Later</button>',
            actions: [
              { id: "to-signup", label: "Get started", targetScreenId: "33333333-3333-4333-8333-333333333333", targetScreenKey: "signup" },
              { id: "to-nowhere", label: "Later", targetScreenId: null },
            ],
          },
        ],
      });
      render(html);
      (document.querySelector('[data-meld-action="to-signup"]') as HTMLElement).click();
      expect(messages).toContainEqual({ source: "orion-frame", type: "goto", screenKey: "signup" });
      expect(document.body.getAttribute("data-meld-unresolved")).toBe("to-signup");
      const before = messages.length;
      (document.querySelector('[data-meld-action="to-nowhere"]') as HTMLElement).click();
      const gotos = messages.slice(before).filter((message) => (message as { type?: string }).type === "goto");
      expect(gotos).toEqual([]);
    } finally {
      Object.defineProperty(window, "parent", { configurable: true, value: originalParent });
    }
  });

  it("asks the host for a layout nav target that isn't in this document", () => {
    const messages: unknown[] = [];
    const originalParent = window.parent;
    Object.defineProperty(window, "parent", {
      configurable: true,
      value: { postMessage: (data: unknown) => messages.push(data) },
    });
    try {
      const layout = {
        id: "L9",
        shellMarkup: '<nav><a data-meld-action="nav-settings">Settings</a></nav><main data-meld-slot></main>',
        shellStyles: "",
        actions: [{ id: "nav-settings", label: "Settings", targetScreenId: null, targetScreenKey: "settings" }],
      };
      const html = buildPrototypeDocument({
        startScreenId: "h1",
        tokenCss: "",
        screens: [{ styles: "", script: null, id: "h1", name: "Home", markup: "<p>home</p>", actions: [], layout }],
      });
      render(html);
      (document.querySelector('[data-meld-action="layout__nav-settings"]') as HTMLElement).click();
      expect(messages).toContainEqual({ source: "orion-frame", type: "goto", screenKey: "settings" });
    } finally {
      Object.defineProperty(window, "parent", { configurable: true, value: originalParent });
    }
  });

  it("selects one vibe card per group, toggles a multi-select, and styles from data-meld-selected", () => {
    const base = { styles: "", script: null, layout: null as null };
    const html = buildPrototypeDocument({
      startScreenId: "s1",
      tokenCss: "",
      screens: [
        {
          ...base,
          id: "s1",
          name: "Choose Your Vibe",
          markup:
            '<div><button id="calm" data-meld-choice="vibe" data-meld-selected><span id="calm-label">Calm</span></button>' +
            '<button id="bold" data-meld-choice="vibe">Bold</button></div>' +
            '<div data-meld-multiple><button id="a" data-meld-choice="chip">A</button>' +
            '<button id="b" data-meld-choice="chip" data-meld-selected>B</button></div>',
          actions: [],
        },
        {
          ...base,
          id: "s2",
          name: "Later",
          markup: '<button id="later" data-meld-choice="vibe" data-meld-selected>Kept</button>',
          actions: [],
        },
      ],
    });
    render(html);
    const calm = document.getElementById("calm")!;
    const bold = document.getElementById("bold")!;
    expect(calm.hasAttribute("data-meld-selected")).toBe(true);
    expect(calm.getAttribute("aria-pressed")).toBe("true");
    expect(calm.getAttribute("aria-checked")).toBe("true");
    expect(bold.getAttribute("aria-pressed")).toBe("false");

    document.getElementById("calm-label")!.dispatchEvent(
      new MouseEvent("click", { bubbles: true, cancelable: true }),
    );
    expect(calm.hasAttribute("data-meld-selected")).toBe(true);

    bold.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
    expect(bold.hasAttribute("data-meld-selected")).toBe(true);
    expect(bold.getAttribute("aria-pressed")).toBe("true");
    expect(calm.hasAttribute("data-meld-selected")).toBe(false);
    expect(calm.getAttribute("aria-pressed")).toBe("false");
    expect(document.getElementById("later")!.hasAttribute("data-meld-selected")).toBe(true);

    const a = document.getElementById("a")!;
    const b = document.getElementById("b")!;
    a.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
    expect(a.hasAttribute("data-meld-selected")).toBe(true);
    expect(b.hasAttribute("data-meld-selected")).toBe(true);
    b.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
    expect(b.hasAttribute("data-meld-selected")).toBe(false);
    expect(a.hasAttribute("data-meld-selected")).toBe(true);
  });

  it("toggles data-meld-on, switches tabs, and holds a required action until a choice exists", () => {
    const base = { styles: "", script: null, layout: null as null };
    const html = buildPrototypeDocument({
      startScreenId: "s1",
      tokenCss: "",
      screens: [
        {
          ...base,
          id: "s1",
          name: "Choose",
          markup:
            '<button id="sw" data-meld-toggle>Alerts</button>' +
            '<button id="mon" data-meld-tab="days:mon" data-meld-selected>Mon</button>' +
            '<button id="tue" data-meld-tab="days:tue">Tue</button>' +
            '<section id="mon-panel" data-meld-panel="days:mon">Monday</section>' +
            '<section id="tue-panel" data-meld-panel="days:tue">Tuesday</section>' +
            '<button id="calm" data-meld-choice="vibe">Calm</button>' +
            '<button id="go" data-meld-action="go" data-meld-requires="vibe">Continue</button>' +
            '<input id="name" type="text">' +
            '<textarea id="notes"></textarea>',
          actions: [{ id: "go", label: "Continue", targetScreenId: "s2" }],
        },
        { ...base, id: "s2", name: "Next", markup: "<p>Next</p>", actions: [] },
      ],
    });
    render(html);

    const sw = document.getElementById("sw")!;
    expect(sw.hasAttribute("data-meld-on")).toBe(false);
    expect(sw.getAttribute("aria-pressed")).toBe("false");
    sw.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
    expect(sw.hasAttribute("data-meld-on")).toBe(true);
    expect(sw.getAttribute("aria-pressed")).toBe("true");
    sw.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
    expect(sw.hasAttribute("data-meld-on")).toBe(false);

    expect(document.getElementById("mon")!.hasAttribute("data-meld-selected")).toBe(true);
    expect(document.getElementById("mon-panel")!.hidden).toBe(false);
    expect(document.getElementById("tue-panel")!.hidden).toBe(true);
    document.getElementById("tue")!.dispatchEvent(
      new MouseEvent("click", { bubbles: true, cancelable: true }),
    );
    expect(document.getElementById("tue")!.getAttribute("aria-selected")).toBe("true");
    expect(document.getElementById("tue")!.hasAttribute("data-meld-selected")).toBe(true);
    expect(document.getElementById("mon")!.hasAttribute("data-meld-selected")).toBe(false);
    expect(document.getElementById("tue-panel")!.hidden).toBe(false);
    expect(document.getElementById("mon-panel")!.hidden).toBe(true);

    const go = document.getElementById("go") as HTMLButtonElement;
    expect(go.getAttribute("aria-disabled")).toBe("true");
    expect(go.disabled).toBe(true);
    go.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
    expect(document.querySelector('[data-meld-screen="s1"]')!.hasAttribute("hidden")).toBe(false);

    const input = document.getElementById("name") as HTMLInputElement;
    const notes = document.getElementById("notes") as HTMLTextAreaElement;
    input.value = "Ada";
    notes.value = "hello";
    const typing = new MouseEvent("click", { bubbles: true, cancelable: true });
    input.dispatchEvent(typing);
    expect(typing.defaultPrevented).toBe(false);
    expect(input.value).toBe("Ada");
    expect(notes.value).toBe("hello");

    document.getElementById("calm")!.dispatchEvent(
      new MouseEvent("click", { bubbles: true, cancelable: true }),
    );
    expect(go.getAttribute("aria-disabled")).toBe("false");
    expect(go.disabled).toBe(false);
    go.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
    expect(document.querySelector('[data-meld-screen="s2"]')!.hasAttribute("hidden")).toBe(false);
    expect(document.querySelector('[data-meld-screen="s1"]')!.hasAttribute("hidden")).toBe(true);
  });

  it("ignores choice taps while the host is picking elements", () => {
    const html = buildPrototypeDocument({
      startScreenId: "s1",
      tokenCss: "",
      screens: [
        {
          styles: "",
          script: null,
          layout: null,
          id: "s1",
          name: "Vibe",
          markup: '<button id="bold" data-meld-choice="vibe">Bold</button>',
          actions: [],
        },
      ],
    });
    const host = window as Window & { __orionPicking?: boolean };
    host.__orionPicking = true;
    try {
      render(html);
      const bold = document.getElementById("bold")!;
      bold.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
      expect(bold.hasAttribute("data-meld-selected")).toBe(false);
      host.__orionPicking = false;
      bold.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }));
      expect(bold.hasAttribute("data-meld-selected")).toBe(true);
    } finally {
      delete host.__orionPicking;
    }
  });
});
