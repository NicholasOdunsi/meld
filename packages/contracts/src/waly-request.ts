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

const DOC_RE = /\b(docs?|documents?|prd|plan|plans|write[- ]?up|explanation|explain(?:ing)?|notes)\b/i;
const VARIATION_RE = /\b(\d+)\s+(options?|variations?|alternatives?|designs?)\b|\b(options?|variations?|alternatives?)\b|\bdifferent design\b|\bin a separate screen\b|\banother (?:design|version|option)\b/i;
const FLOW_RE = /\b(flow|onboarding|journey|walkthrough|multi[- ]screen)\b/i;
const EDIT_RE = /\b(change|update|edit|tweak|revise|fix|make (?:this|it|the)|rewrite the screen)\b/i;
const RESTYLE_RE = /\b(redesign|restyle|re-?skin|make (?:it|this|the screen) (?:dark|light)|dark mode|light mode|new look|full redesign)\b/i;
const SCREEN_RE = /\b(screen|screens|mockup|prototype|design)\b/i;
const ANSWER_RE = /^(what|why|how|when|who|where|can|could|should|is|are|do|does)\b|\?$/i;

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
 * safety net that keeps a document request from becoming screens.
 */
export function classifyWalyRequest(text: string): WalyClassifiedRequest {
  const request = text.trim();
  const mixed = hasSeveralParts(request);
  const variationCount = countFrom(request);
  const wantsDoc = DOC_RE.test(request);
  const wantsScreens = SCREEN_RE.test(request) || FLOW_RE.test(request) || variationCount != null;
  if (wantsDoc && !(mixed && wantsScreens)) {
    return { requestType: "document", variationCount: null, mixed };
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
  if (SCREEN_RE.test(request)) {
    return { requestType: "create_screen", variationCount: null, mixed };
  }
  if (ANSWER_RE.test(request) || request.length < 80) {
    return { requestType: "answer", variationCount: null, mixed };
  }
  return { requestType: "answer", variationCount: null, mixed };
}

export function requestTypeBuildsScreens(type: WalyRequestType): boolean {
  return type === "edit_scoped" || type === "edit_full" || type === "variations" || type === "create_screen" || type === "create_flow";
}

/** Steps a plan may take for this request type. Navigation and questions stay allowed. */
export function requestTypeAllowsTool(type: WalyRequestType, tool: string): boolean {
  const always = new Set(["open", "close", "focus", "ask", "say", "read_doc"]);
  if (always.has(tool)) return true;
  switch (type) {
    case "document":
      return tool === "write_doc" || tool === "edit_doc";
    case "edit_scoped":
      return tool === "edit_screen" || tool === "edit_element";
    case "edit_full":
      return tool === "edit_screen";
    case "variations":
      return tool === "variations";
    case "create_screen":
      return tool === "create_screen" || tool === "make_board" || tool === "write_doc" || tool === "edit_doc";
    case "create_flow":
      return tool === "design_flow" || tool === "create_screen" || tool === "write_doc" || tool === "edit_doc";
    case "answer":
      return tool === "show_site" || tool === "draw";
  }
}
