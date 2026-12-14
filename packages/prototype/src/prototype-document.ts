import type { DesignScreenPayload } from "./screen-payload";
import { composeScreen, type PrototypeLayout } from "./compose-layout";

// `DesignScreenPayload["layout"]` is the wire-level reuse/create directive;
// a `PrototypeScreen` instead carries the already-resolved shell
// (`PrototypeLayout`) the composer looked up for that directive, so the two
// `layout` meanings are decoupled here rather than intersected into an
// unsatisfiable type.
export type PrototypeScreen = Omit<DesignScreenPayload, "layout"> & {
  id: string;
  name: string;
  layout?: PrototypeLayout | null;
};

export type PrototypeDocumentInput = {
  screens: PrototypeScreen[];
  startScreenId: string;
  tokenCss: string;
  componentCss?: string;
};

// Belt to the sandbox attribute's braces. connect-src 'none' stops fetch, XHR,
// WebSocket, and EventSource; img-src data: stops beacons; form-action and
// base-uri close the two navigation tricks that do not need script.
export const PROTOTYPE_CSP = [
  "default-src 'none'",
  "script-src 'unsafe-inline'",
  "script-src-attr 'none'",
  "style-src 'unsafe-inline'",
  "img-src data:",
  "font-src data:",
  "connect-src 'none'",
  "form-action 'none'",
  "base-uri 'none'",
  "frame-src 'none'",
  "child-src 'none'",
  "object-src 'none'",
].join("; ");

// @keyframes and @font-face are invalid inside a style rule, so they cannot ride
// the nesting block that scopes everything else to one screen.
const HOISTED_AT_RULE = /@(?:keyframes|font-face)\b/gi;

// Within-sandbox integrity fix: a <style> element is also raw text,
// so </style in content breaks the HTML structure.
function neutralizeStyleClose(css: string): string {
  return css.replace(/<\/(style)/gi, "<\\/$1");
}

function splitHoistedAtRules(styles: string): { hoisted: string; scoped: string } {
  // Strip CSS comments before scanning, so a comment mentioning @keyframes
  // or @font-face doesn't corrupt the hoisting.
  styles = styles.replace(/\/\*[\s\S]*?\*\//g, "");

  const hoisted: string[] = [];
  let scoped = "";
  let cursor = 0;

  HOISTED_AT_RULE.lastIndex = 0;
  for (let match = HOISTED_AT_RULE.exec(styles); match; match = HOISTED_AT_RULE.exec(styles)) {
    const start = match.index;
    const open = styles.indexOf("{", start);
    if (open === -1) break;

    let depth = 0;
    let end = open;
    for (; end < styles.length; end += 1) {
      if (styles[end] === "{") depth += 1;
      else if (styles[end] === "}") {
        depth -= 1;
        if (depth === 0) break;
      }
    }

    scoped += styles.slice(cursor, start);
    hoisted.push(styles.slice(start, end + 1));
    cursor = end + 1;
    HOISTED_AT_RULE.lastIndex = cursor;
  }

  scoped += styles.slice(cursor);
  return { hoisted: hoisted.join("\n"), scoped: scoped.trim() };
}

// A screen's styles are nested under its own section, where `:root` would mean
// "a document root inside this section" and match nothing -- so variables a
// screen declares on :root (e.g. --ink for its primary button) would never be
// defined. Point :root at the section itself instead.
function rootToScope(css: string): string {
  return css.replace(/:root\b/g, "&");
}

// The route table is data, not code. Escaping `<` means a label can never close
// the block it lives in.
function embedJson(value: unknown): string {
  return JSON.stringify(value).replace(/</g, "\\u003c");
}

function escapeAttribute(value: string): string {
  return value.replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;");
}

const HARNESS = `
(function () {
  var routes = JSON.parse(document.getElementById("meld-routes").textContent);
  var keysEl = document.getElementById("meld-route-keys");
  var keys = keysEl ? JSON.parse(keysEl.textContent) : {};
  var screens = Array.prototype.slice.call(
    document.querySelectorAll("[data-meld-screen]")
  );

  // Declarative controls. The host sets window.__orionPicking while tweak mode
  // is on; absent (a prototype shown on its own) means the screen is in use.
  function inUse() {
    return typeof window === "undefined" || window.__orionPicking !== true;
  }

  function scopeOf(node) {
    var screen = node;
    while (screen && screen !== document.body && !(screen.hasAttribute && screen.hasAttribute("data-meld-screen"))) {
      screen = screen.parentElement;
    }
    return screen && screen !== document.body ? screen : document.body;
  }

  function screenKey(node) {
    var screen = scopeOf(node);
    if (screen && screen.getAttribute && screen.hasAttribute && screen.hasAttribute("data-meld-screen")) {
      return screen.getAttribute("data-meld-screen") || "";
    }
    return "";
  }

  function choiceRoot(item) {
    var screen = scopeOf(item);
    var node = item.parentElement;
    while (node && node !== screen && node !== document.body) {
      if (node.hasAttribute && node.hasAttribute("data-meld-multiple")) return node;
      node = node.parentElement;
    }
    return screen || document.body;
  }

  function setSelected(el, on) {
    if (!el.setAttribute) return;
    if (on) el.setAttribute("data-meld-selected", "");
    else el.removeAttribute("data-meld-selected");
    el.setAttribute("aria-pressed", on ? "true" : "false");
    el.setAttribute("aria-checked", on ? "true" : "false");
  }

  function setOn(el, on) {
    if (!el.setAttribute) return;
    if (on) el.setAttribute("data-meld-on", "");
    else el.removeAttribute("data-meld-on");
    el.setAttribute("aria-pressed", on ? "true" : "false");
    el.setAttribute("aria-checked", on ? "true" : "false");
    if (typeof el.checked === "boolean" && String(el.type).toLowerCase() === "checkbox") el.checked = on;
  }

  function choicesIn(root, group) {
    if (!root || !root.querySelectorAll) return [];
    var found = [];
    var nodes = root.querySelectorAll("[data-meld-choice]");
    Array.prototype.forEach.call(nodes, function (el) {
      if (el.getAttribute && el.getAttribute("data-meld-choice") === group) found.push(el);
    });
    return found;
  }

  function groupHasChoice(scope, group) {
    var nodes = choicesIn(scope, group);
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].hasAttribute && nodes[i].hasAttribute("data-meld-selected")) return true;
    }
    return false;
  }

  function selectChoice(item) {
    var group = item.getAttribute("data-meld-choice");
    if (!group) return;
    var root = choiceRoot(item);
    if (root.hasAttribute && root.hasAttribute("data-meld-multiple")) {
      setSelected(item, !item.hasAttribute("data-meld-selected"));
    } else {
      var peers = choicesIn(root, group);
      for (var i = 0; i < peers.length; i++) setSelected(peers[i], peers[i] === item);
    }
    syncRequires(scopeOf(item));
  }

  function setDisabled(el, disabled) {
    if (!el.setAttribute) return;
    el.setAttribute("aria-disabled", disabled ? "true" : "false");
    if (typeof el.disabled === "boolean") el.disabled = disabled;
  }

  function syncRequires(scope) {
    if (!scope || !scope.querySelectorAll) return;
    var nodes = scope.querySelectorAll("[data-meld-requires]");
    Array.prototype.forEach.call(nodes, function (el) {
      var group = el.getAttribute && el.getAttribute("data-meld-requires");
      if (!group) return;
      setDisabled(el, !groupHasChoice(scopeOf(el), group));
    });
  }

  function splitPair(value) {
    if (!value) return null;
    var i = value.indexOf(":");
    if (i <= 0 || i >= value.length - 1) return null;
    return { group: value.slice(0, i), id: value.slice(i + 1) };
  }

  function activateTab(tab) {
    var pair = splitPair(tab.getAttribute("data-meld-tab"));
    if (!pair) return;
    var scope = scopeOf(tab);
    if (!scope.querySelectorAll) return;
    Array.prototype.forEach.call(scope.querySelectorAll("[data-meld-tab]"), function (el) {
      var other = splitPair(el.getAttribute("data-meld-tab"));
      if (!other || other.group !== pair.group) return;
      var on = el === tab;
      if (on) el.setAttribute("data-meld-selected", "");
      else el.removeAttribute("data-meld-selected");
      el.setAttribute("aria-selected", on ? "true" : "false");
    });
    Array.prototype.forEach.call(scope.querySelectorAll("[data-meld-panel]"), function (el) {
      var other = splitPair(el.getAttribute("data-meld-panel"));
      if (!other || other.group !== pair.group) return;
      el.hidden = other.id !== pair.id;
    });
  }

  function isTypingTarget(node) {
    if (!node || !node.tagName) return false;
    var tag = String(node.tagName).toLowerCase();
    if (tag === "textarea" || tag === "select") return true;
    if (tag !== "input") return false;
    var type = String((node.getAttribute && node.getAttribute("type")) || "text").toLowerCase();
    return type !== "button" && type !== "submit" && type !== "reset" && type !== "checkbox" && type !== "radio" && type !== "image";
  }

  function syncDeclarative() {
    var seen = {};
    Array.prototype.forEach.call(document.querySelectorAll("[data-meld-choice]"), function (el) {
      if (!el.getAttribute || !el.hasAttribute) return;
      var group = el.getAttribute("data-meld-choice");
      if (!group) return;
      var root = choiceRoot(el);
      var multiple = root.hasAttribute && root.hasAttribute("data-meld-multiple");
      if (multiple) {
        setSelected(el, el.hasAttribute("data-meld-selected"));
        return;
      }
      var key = screenKey(el) + "\\n" + group;
      if (el.hasAttribute("data-meld-selected")) {
        if (seen[key]) setSelected(el, false);
        else { seen[key] = true; setSelected(el, true); }
      } else setSelected(el, false);
    });
    Array.prototype.forEach.call(document.querySelectorAll("[data-meld-toggle]"), function (el) {
      if (!el.hasAttribute || !el.hasAttribute("data-meld-toggle")) return;
      setOn(el, el.hasAttribute("data-meld-on"));
    });
    var tabChosen = {};
    var tabFirst = {};
    Array.prototype.forEach.call(document.querySelectorAll("[data-meld-tab]"), function (el) {
      if (!el.getAttribute || !el.hasAttribute) return;
      var pair = splitPair(el.getAttribute("data-meld-tab"));
      if (!pair) return;
      var key = screenKey(el) + "\\n" + pair.group;
      if (!tabFirst[key]) tabFirst[key] = el;
      if (el.hasAttribute("data-meld-selected") && !tabChosen[key]) tabChosen[key] = el;
    });
    var tabStarted = {};
    Array.prototype.forEach.call(document.querySelectorAll("[data-meld-tab]"), function (el) {
      if (!el.getAttribute) return;
      var pair = splitPair(el.getAttribute("data-meld-tab"));
      if (!pair) return;
      var key = screenKey(el) + "\\n" + pair.group;
      if (tabStarted[key]) return;
      tabStarted[key] = true;
      activateTab(tabChosen[key] || tabFirst[key]);
    });
    syncRequires(document);
  }

  function show(id) {
    var next = null;
    screens.some(function (screen) {
      if (screen.getAttribute("data-meld-screen") === id) {
        next = screen;
        return true;
      }
      return false;
    });
    if (!next) return false;
    screens.forEach(function (screen) {
      screen.hidden = screen !== next;
    });
    document.body.setAttribute("data-meld-current", id);
    if (next.hasAttribute("data-meld-layout")) {
      var tbl = routes[id] || {};
      var controls = next.querySelectorAll("[data-meld-action]");
      Array.prototype.forEach.call(controls, function (el) {
        var act = el.getAttribute("data-meld-action");
        if (act.indexOf("layout__") !== 0) return;
        if (Object.prototype.hasOwnProperty.call(tbl, act) && tbl[act] === id) {
          el.setAttribute("data-meld-active", "");
        } else {
          el.removeAttribute("data-meld-active");
        }
      });
      var crumb = next.querySelector("[data-meld-crumb]");
      if (crumb) { crumb.textContent = next.getAttribute("aria-label") || ""; }
    }
    if (picker) picker.value = id;
    if (typeof window !== "undefined" && window.parent && window.parent !== window) {
      window.parent.postMessage({
        type: "meld:screen",
        screenId: id,
        formFactor: next.getAttribute("data-meld-form-factor") || "desktop"
      }, "*");
    }
    return true;
  }

  document.addEventListener("click", function (event) {
    // Tweak mode picks elements. Use-it mode (and a prototype with no host) runs these controls.
    if (!inUse()) return;
    var node = event.target;
    if (!node || node === document.body || isTypingTarget(node)) return;
    var kind = null;
    while (node && node !== document.body) {
      if (node.hasAttribute && node.hasAttribute("data-meld-choice")) { kind = "choice"; break; }
      if (node.hasAttribute && node.hasAttribute("data-meld-toggle")) { kind = "toggle"; break; }
      if (node.hasAttribute && node.hasAttribute("data-meld-tab")) { kind = "tab"; break; }
      if (node.hasAttribute && node.hasAttribute("data-meld-action")) { kind = "action"; break; }
      node = node.parentElement;
    }
    if (!node || node === document.body || !kind) return;
    if (kind !== "action") {
      event.preventDefault();
      if (event.stopImmediatePropagation) event.stopImmediatePropagation();
      if (kind === "choice") selectChoice(node);
      else if (kind === "toggle") setOn(node, !node.hasAttribute("data-meld-on"));
      else activateTab(node);
      return;
    }
    event.preventDefault();

    var requires = node.getAttribute("data-meld-requires");
    if (requires && !groupHasChoice(scopeOf(node), requires)) return;

    var action = node.getAttribute("data-meld-action");
    var screenEl = node;
    while (screenEl && screenEl !== document.body && !screenEl.hasAttribute("data-meld-screen")) {
      screenEl = screenEl.parentElement;
    }
    var screenId = screenEl && screenEl.getAttribute
      ? screenEl.getAttribute("data-meld-screen")
      : null;
    var table = screenId && routes[screenId] ? routes[screenId] : {};
    var target = Object.prototype.hasOwnProperty.call(table, action)
      ? table[action]
      : null;
    if (target === null || !show(target)) {
      // The screen isn't in this document. If the action names one by key,
      // ask the host to open it. A top-level page is its own parent.
      var keyTable = screenId && keys[screenId] ? keys[screenId] : {};
      var key = Object.prototype.hasOwnProperty.call(keyTable, action) ? keyTable[action] : null;
      if (typeof key === "string" && key && typeof window !== "undefined" && window.parent) {
        window.parent.postMessage({ source: "orion-frame", type: "goto", screenKey: key }, "*");
      }
      document.body.setAttribute("data-meld-unresolved", action);
      return;
    }
    document.body.removeAttribute("data-meld-unresolved");
  });

  var picker = document.getElementById("meld-screen-picker");
  if (picker) {
    picker.addEventListener("change", function () {
      show(picker.value);
    });
  }

  syncDeclarative();
  show(document.body.getAttribute("data-meld-start"));
})();
`.trim();

export function buildPrototypeDocument(input: PrototypeDocumentInput): string {
  if (!input.screens.some((screen) => screen.id === input.startScreenId)) {
    throw new Error(`Unknown start screen: ${input.startScreenId}`);
  }

  const composedByScreen = new Map(
    input.screens.map((screen) => [screen.id, composeScreen(screen)] as const),
  );

  const routes: Record<string, Record<string, string | null>> = {};
  const keys: Record<string, Record<string, string | null>> = {};
  for (const screen of input.screens) {
    routes[screen.id] = composedByScreen.get(screen.id)!.routes;
    keys[screen.id] = composedByScreen.get(screen.id)!.keys;
  }

  const hoisted: string[] = [];
  const scoped: string[] = [];
  const layoutStylesById = new Map<string, string>();
  for (const screen of input.screens) {
    const composed = composedByScreen.get(screen.id)!;
    const split = splitHoistedAtRules(composed.contentStyles);
    if (split.hoisted) hoisted.push(split.hoisted);
    if (split.scoped) {
      scoped.push(
        `[data-meld-screen="${screen.id}"] { ${rootToScope(split.scoped)} }`,
      );
    }
    if (composed.layoutStyles && !layoutStylesById.has(composed.layoutStyles.id)) {
      layoutStylesById.set(composed.layoutStyles.id, composed.layoutStyles.css);
    }
  }
  for (const [layoutId, css] of layoutStylesById) {
    const split = splitHoistedAtRules(css);
    if (split.hoisted) hoisted.push(split.hoisted);
    if (split.scoped) {
      scoped.push(`[data-meld-layout="${layoutId}"] { ${split.scoped} }`);
    }
  }

  const sections = input.screens.map((screen) => {
    const composed = composedByScreen.get(screen.id)!;
    const hidden = screen.id === input.startScreenId ? "" : " hidden";
    const layoutAttr = composed.layoutStyles
      ? ` data-meld-layout="${escapeAttribute(composed.layoutStyles.id)}"`
      : "";
    const formFactorAttr = screen.formFactor
      ? ` data-meld-form-factor="${escapeAttribute(screen.formFactor)}"`
      : "";
    return `<section data-meld-screen="${screen.id}" aria-label="${escapeAttribute(
      screen.name,
    )}"${formFactorAttr}${layoutAttr}${hidden}>${composed.markup}</section>`;
  });

  const pickerOptions = input.screens.map((screen) => {
    const selected = screen.id === input.startScreenId ? " selected" : "";
    return `<option value="${escapeAttribute(screen.id)}"${selected}>${escapeAttribute(
      screen.name,
    )}</option>`;
  });
  const picker = `<select id="meld-screen-picker" data-meld-screen-picker style="position:fixed;top:8px;right:8px;z-index:2147483647;">${pickerOptions.join(
    "",
  )}</select>`;

  // screen.script is intentionally ignored. Only this fixed routing harness is
  // executable, even when a legacy caller bypasses the validated entry point.
  return [
    "<!DOCTYPE html>",
    '<html lang="en">',
    "<head>",
    '<meta charset="utf-8">',
    `<meta http-equiv="Content-Security-Policy" content="${PROTOTYPE_CSP}">`,
    `<style>${neutralizeStyleClose(input.tokenCss)}</style>`,
    input.componentCss ? `<style>${neutralizeStyleClose(input.componentCss)}</style>` : "",
    hoisted.length ? `<style>${neutralizeStyleClose(hoisted.join("\n"))}</style>` : "",
    scoped.length ? `<style>${neutralizeStyleClose(scoped.join("\n"))}</style>` : "",
    "</head>",
    `<body data-meld-start="${input.startScreenId}">`,
    picker,
    ...sections,
    `<script type="application/json" id="meld-routes">${embedJson(routes)}</script>`,
    `<script type="application/json" id="meld-route-keys">${embedJson(keys)}</script>`,
    `<script>${HARNESS}</script>`,
    "</body>",
    "</html>",
  ]
    .filter(Boolean)
    .join("\n");
}
