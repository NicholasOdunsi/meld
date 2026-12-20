import { z } from "zod";

/** The kind of thing the owner asked for. Downstream work must stay inside this kind. */
export const WalyRequestTypeSchema = z.enum([
  "edit_scoped",
  "edit_full",
  "variations",
  "create_screen",
  "create_flow",
  "document",
  "answer",
]);
export type WalyRequestType = z.infer<typeof WalyRequestTypeSchema>;

export const WALY_VARIATION_MIN = 2;
export const WALY_VARIATION_MAX = 12;

export const WalyVariationCountSchema = z.number().int().min(WALY_VARIATION_MIN).max(WALY_VARIATION_MAX);

export interface WalyClassifiedRequest {
  requestType: WalyRequestType;
  variationCount: number | null;
  /** True when the words name two kinds, such as a doc and then screens. */
  mixed: boolean;
}

// Only clearly doc-shaped phrasing is a document: "write a doc about…",
// "give me a PRD", "update the document". Words like "plan" or "notes" are
// not enough ("design screens based on the plan", "add a notes field").
const DOC_NOUN = String.raw`(?:docs?|documents?|prd|write-?up|spec)`;
const DOC_ASK_RE = new RegExp(
  String.raw`\b(?:write|draft|create|make|give|start|prepare|put together)\s+(?:me\s+|us\s+)?(?:up\s+)?(?:a|an|the|my|our|this|that)?\s*(?:short|quick|brief|new|full|one-page|product|design)?\s*${DOC_NOUN}\b`,
  "i",
);
const DOC_EDIT_RE = new RegExp(
  String.raw`\b(?:update|edit|revise|change|rewrite|fix|format|shorten|expand)\s+(?:the|my|our|this|that)\s+(?:open\s+)?${DOC_NOUN}\b`,
  "i",
);
const VARIATION_RE = /\b(\d+)\s+(options?|variations?|alternatives?|designs?|versions?)\b|\b(options?|variations?|alternatives?)\b|\bdifferent design\b|\bin a separate screen\b|\banother (?:design|version|option)\b/i;
const FLOW_RE = /\b(flow|onboarding|journey|walkthrough|multi[- ]screen)\b/i;
const EDIT_RE = /\b(change|update|edit|tweak|revise|fix|add|remove|delete|move|replace|rename|make (?:this|it|the)|rewrite the screen)\b/i;
const RESTYLE_RE = /\b(redesign|restyle|re-?skin|make (?:it|this|the screen) (?:dark|light)(?:er)?|(?:dark|light) (?:mode|theme)|new look|full redesign)\b/i;
const SCREEN_RE = /\b(screens?|pages?|mockups?|prototypes?|designs?|ui)\b/i;

// Words for screens and their parts. The Mac's WalyDesign.swift keeps the same
// two lists (DOC_NOUN, BUILD_WORDS); WalyRequestKindTests reads this file and
// fails when they drift.
const BUILD_WORDS = String.raw`(?:screens?|pages?|flows?|mockups?|prototypes?|onboarding|variations?|options?|links?|buttons?|header|footer|nav(?:bar|igation)?|menus?|fields?|forms?|cards?|sections?|modals?|banners?|icons?|logos?|tabs?)`;
// A doc word naming a screen part: "docs page", "documents screen", "spec
// link". "write a PRD for the settings page" is still a document.
const DOC_AS_SCREEN_RE = new RegExp(String.raw`\b${DOC_NOUN}\s+${BUILD_WORDS}\b`, "i");

/**
 * True only for clearly doc-shaped phrasing, never for a stray "plan" or
 * "notes". Screen words later in the request ("a doc explaining the onboarding
 * flow") don't change that; a doc word used as a screen part ("make the docs
 * page", "fix the spec link") does.
 */
export function isDocumentRequest(text: string): boolean {
  return (DOC_ASK_RE.test(text) || DOC_EDIT_RE.test(text)) && !DOC_AS_SCREEN_RE.test(text);
}

/**
 * A clear question to answer, not a request phrased as one: it starts with a
 * question word, or "can/could you explain / tell me / show me how…", and ends
 * with "?". "how about a darker header?", "can you add a search bar?" and
 * "can you show me 3 options?" are requests.
 */
export function isClearQuestion(text: string): boolean {
  const request = text.trim();
  return request.endsWith("?")
    && /^(?:what|why|how|when|who|where|which|is|are|does|do|(?:can|could) you (?:explain|tell me|show me (?:how|where|what|which|why)))\b/i.test(request)
    && !/^(how about|what if|what about|why not)\b/i.test(request);
}

/** Broad restyles rewrite the whole screen. They are not patch edits. */
export function isBroadRestyle(text: string): boolean {
  return RESTYLE_RE.test(text);
}

/** Patch edits apply only to scoped changes of an existing screen. */
export function shouldUsePatchEdit(
  requestType: WalyRequestType | null | undefined,
  hasCurrentVersion: boolean,
): boolean {
  return hasCurrentVersion && requestType === "edit_scoped";
}

function countFrom(text: string): number | null {
  const numbered = text.match(/\b(\d+)\s+(?:options?|variations?|alternatives?|designs?)\b/i);
  if (numbered) {
    const n = Number(numbered[1]);
    if (n >= WALY_VARIATION_MIN && n <= WALY_VARIATION_MAX) return n;
  }
  if (VARIATION_RE.test(text)) return 3;
  return null;
}

function hasSeveralParts(text: string): boolean {
  const lowered = text.toLowerCase();
  return [" then ", ", then", " and then ", " after that", " also ", ";"].some((marker) => lowered.includes(marker))
    || text.split(/[.!?]/).map((part) => part.trim()).filter(Boolean).length >= 2;
}

/**
 * Deterministic reading of a request. Models still classify, but this is the
 * safety net that keeps a document request from becoming screens. Anything
 * without a clear signal is a screen request, never dropped as an answer.
 */
export function classifyWalyRequest(text: string): WalyClassifiedRequest {
  const request = text.trim();
  const mixed = hasSeveralParts(request);
  const variationCount = countFrom(request);
  const wantsScreens = SCREEN_RE.test(request) || FLOW_RE.test(request) || variationCount != null;
  if (isDocumentRequest(request) && !(mixed && wantsScreens)) {
    return { requestType: "document", variationCount: null, mixed };
  }
  if (isClearQuestion(request)) {
    return { requestType: "answer", variationCount: null, mixed };
  }
  if (variationCount != null) {
    return { requestType: "variations", variationCount, mixed };
  }
  if (isBroadRestyle(request)) {
    return { requestType: "edit_full", variationCount: null, mixed };
  }
  if (FLOW_RE.test(request) && !EDIT_RE.test(request)) {
    return { requestType: "create_flow", variationCount: null, mixed };
  }
  if (EDIT_RE.test(request)) {
    return { requestType: "edit_scoped", variationCount: null, mixed };
  }
  return { requestType: "create_screen", variationCount: null, mixed };
}

export function requestTypeBuildsScreens(type: WalyRequestType): boolean {
  return type === "edit_scoped" || type === "edit_full" || type === "variations" || type === "create_screen" || type === "create_flow";
}

const DOC_TOOLS = new Set(["write_doc", "edit_doc"]);
const BUILD_TOOLS = new Set(["create_screen", "design_flow", "variations", "make_board", "edit_screen", "edit_element"]);

/** Steps a plan may take for this request type. Navigation and questions stay allowed. */
export function requestTypeAllowsTool(type: WalyRequestType, tool: string): boolean {
  const always = new Set(["open", "close", "focus", "ask", "say", "read_doc"]);
  if (always.has(tool)) return true;
  switch (type) {
    case "document":
      return DOC_TOOLS.has(tool);
    case "edit_scoped":
      return tool === "edit_screen" || tool === "edit_element";
    case "edit_full":
      return tool === "edit_screen";
    case "variations":
      return tool === "variations";
    case "create_screen":
      return tool === "create_screen" || tool === "make_board" || DOC_TOOLS.has(tool);
    case "create_flow":
      return tool === "design_flow" || tool === "create_screen" || DOC_TOOLS.has(tool);
    case "answer":
      return tool === "show_site" || tool === "draw";
  }
}

/**
 * A whole plan stays inside its type. A mixed "doc, then screens" request may
 * be labelled document: once a doc step has run, later steps may build or edit
 * screens ("write the doc, then edit the login screen").
 */
export function planStaysInRequestType(type: WalyRequestType, tools: readonly string[]): boolean {
  let wroteDoc = false;
  return tools.every((tool) => {
    if (DOC_TOOLS.has(tool)) wroteDoc = true;
    if (requestTypeAllowsTool(type, tool)) return true;
    return type === "document" && wroteDoc && BUILD_TOOLS.has(tool);
  });
}
