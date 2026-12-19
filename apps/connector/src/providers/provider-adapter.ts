import { ScreenEdits } from "../tasks/design-screen-edit";
import {
  DesignFlowPlanResultSchema,
  DesignProfileSchema,
  MAX_RESULT_BYTES,
  PRDDocumentSchema,
  PrdSectionAssistEnvelopeSchema,
  PrdSectionRevisionEnvelopeSchema,
  RoomProposedActionSchema,
  RoomReplyResultSchema,
  FlowDocumentSchema,
  StarRouteResultSchema,
  WalyActionResultSchema,
  WalyDocResultSchema,
  WalyDrawingResultSchema,
  WalyStepResultSchema,
  type PRDDocument,
  type DesignFlowPlanResult,
  type DesignProfile,
  type FlowDocument,
  type PrdSectionAssistEnvelope,
  type Provider,
  type ModelName,
  type RoomProposedAction,
  type RoomReplyResult,
  type TaskErrorCode,
  type StarRouteResult,
  type WalyActionResult,
  type WalyDocResult,
  type WalyDrawingResult,
  type WalyStepResult,
} from "@meld/contracts";
import {
  DesignScreenBatchSchema,
  canvasFilesAsRecords,
  findScreenSafetyViolations,
  type DesignScreenBatch,
} from "@meld/prototype";
import type { ConnectorPaths } from "../config/paths";
import type { TaskWorkspace } from "../security/task-workspace";
import type { ContextManifest } from "../tasks/product-agent-prompt";
import type { ProcessResult, ProcessRunner } from "./process-runner";

/**
 * What one managed provider run produced, in Meld's own vocabulary. Adapters
 * translate every provider dialect into this; nothing downstream ever sees a
 * provider's own event names, text, or error strings.
 */
export type ProviderEvent =
  | { type: "progress"; label: string; percent?: number }
  | { type: "text_delta"; text: string }
  | { type: "completed"; result: unknown }
  | { type: "failed"; code: TaskErrorCode; message: string };

/**
 * How many events one run may emit before Meld stops believing it is a room
 * reply. A content-only turn produces a handful; hundreds means the client is
 * doing something a content-only turn does not do.
 */
export const MAX_PROVIDER_EVENTS = 200;

/**
 * How much provider output Meld will interpret. Anything larger cannot become a
 * valid result anyway — the result envelope itself is capped at this size — so
 * it is rejected before it is parsed rather than after.
 */
export const MAX_PROVIDER_OUTPUT_BYTES = MAX_RESULT_BYTES;

export type ExecutableProviderTaskKind =
  | "star_route"
  | "waly_action"
  | "waly_step"
  | "waly_doc"
  | "waly_drawing"
  | "room_reply"
  | "prd_generate"
  | "prd_revise"
  | "prd_section_revise"
  | "prd_section_assist"
  | "user_flow_generate"
  | "design_profile_distill"
  | "design_screen_generate"
  | "design_flow_plan";

export interface ProviderAdapterRequest {
  workspace: TaskWorkspace;
  /** The untrusted half of the prompt: Meld's instruction line plus JSON data. */
  prompt: string;
  images?: string[];
  /** The versioned Product Agent instructions. */
  systemPrompt: string;
  /** The identifiers this reply is allowed to cite. */
  manifest: ContextManifest;
  /** Defaults to room_reply for direct adapter callers kept for compatibility. */
  kind?: ExecutableProviderTaskKind;
  /** True only for an explicitly requested Research Agent web task. */
  webSearch?: boolean;
  /** Requested exact model. Adapters validate it against their release list. */
  model?: ModelName | null;
  signal?: AbortSignal;
}

export interface ProviderAdapter {
  readonly provider: Provider;
  run(request: ProviderAdapterRequest): Promise<readonly ProviderEvent[]>;
}

export interface ProviderAdapterDependencies {
  paths: ConnectorPaths;
  /** The single choke point for provider process control. */
  processRunner: ProcessRunner;
}

/**
 * Substrings that mark an event as a capability rather than content.
 *
 * They are matched against event and item *type* names only — never against a
 * model's prose — so a reply that mentions the word "shell" is content while an
 * event of type `local_shell_call` is a boundary violation. Matching on
 * substrings rather than an enumerated list is deliberate: a provider release
 * that adds `some_new_tool_call` is caught by the same rule that catches
 * `mcp_tool_call`, without Meld having to have heard of it first.
 *
 * `read` is *not* a marker: it appears inside `thread.started`, which is the
 * ordinary first event of every Codex run.
 */
const CAPABILITY_MARKERS: readonly string[] = [
  "tool",
  "command",
  "exec",
  "shell",
  "bash",
  "patch",
  "file",
  "write",
  "edit",
  "mcp",
  "browser",
  "web",
  "search",
  "fetch",
  "terminal",
  "computer",
];

const WEB_RESEARCH_EVENT_TYPES = new Set([
  "web_search",
  "web_search_call",
  "web_search_result",
  "web_search_tool_result",
  "web_fetch",
  "web_fetch_call",
  "web_fetch_result",
  "web_fetch_tool_result",
]);

export function forbiddenCapability(
  type: string,
  webSearch = false,
): boolean {
  const normalized = type.toLowerCase();
  if (webSearch && WEB_RESEARCH_EVENT_TYPES.has(normalized)) {
    return false;
  }
  return CAPABILITY_MARKERS.some((marker) => normalized.includes(marker));
}

/**
 * The message Meld reports for each failure.
 *
 * These are Meld's words, never the provider's. A provider's own error text can
 * quote the prompt, the room, or a credential path back at us, and the whole of
 * this feature forbids emitting any of those, so provider text is used only to
 * *classify* a failure and is then discarded.
 */
export function failureMessage(
  provider: Provider,
  code: TaskErrorCode,
): string {
  const label = provider === "deepseek" ? "DeepSeek API" : `managed ${provider} client`;
  switch (code) {
    case "authentication_required":
      return provider === "deepseek"
        ? "DeepSeek is not configured. Set DEEPSEEK_API_KEY for the connector."
        : `The managed ${provider} client is not signed in.`;
    case "usage_limit_reached":
      return provider === "deepseek"
        ? "The DeepSeek API has reached its usage limit."
        : `The managed ${provider} subscription has reached its usage limit.`;
    case "provider_unavailable":
      return `The ${label} could not complete this reply.`;
    case "malformed_output":
      return `The ${label} did not return a valid room reply.`;
    case "security_boundary_violated":
      return `The ${label} attempted an action outside Meld's content-only boundary.`;
    case "cancelled":
      return "The room reply was cancelled.";
    default:
      return `The ${label} failed for an unknown reason.`;
  }
}

const MAX_REASON_CHARS = 200;

/**
 * `reason` must be Meld-worded (schema paths, rule names) -- never provider or
 * model text, for the same reason failureMessage never quotes the provider.
 */
export function providerFailure(
  provider: Provider,
  code: TaskErrorCode,
  reason?: string,
): ProviderEvent {
  const base = failureMessage(provider, code);
  if (!reason) return { type: "failed", code, message: base };
  const trimmed =
    reason.length > MAX_REASON_CHARS
      ? `${reason.slice(0, MAX_REASON_CHARS - 1)}…`
      : reason;
  return {
    type: "failed",
    code,
    message: `${base.replace(/\.$/, "")} (${trimmed}).`,
  };
}

/**
 * Sorts a provider's own failure text into a Meld error code. The text itself
 * never leaves this function.
 */
const CLASSIFIERS: readonly [RegExp, TaskErrorCode][] = [
  [
    /invalid_json_schema|invalid schema|response_format|output schema/i,
    "malformed_output",
  ],
  [
    // "session limit" is Claude's own wording for a subscription cap
    // ("You've hit your session limit · resets 2:10pm"); without it the cap read
    // as an unknown failure instead of the usage-limit banner that explains it.
    /usage limit|session limit|rate limit|rate_limit|quota|429|too many requests|resets? (at|in)|try again (at|in|after)/i,
    "usage_limit_reached",
  ],
  [
    /not logged in|logged out|\/login|log in|sign in|unauthori[sz]ed|authenticat|invalid api key|credential|401\b|403\b/i,
    "authentication_required",
  ],
  [
    /unavailable|overloaded|5\d\d\b|network|econn|enotfound|etimedout|timed out|offline|connection|dns/i,
    "provider_unavailable",
  ],
];

export function classifyProviderFailure(text: string): TaskErrorCode {
  for (const [shape, code] of CLASSIFIERS) {
    if (shape.test(text)) {
      return code;
    }
  }
  return "unknown";
}

export type RoomReplyVerdict =
  | { ok: true; result: RoomReplyResult }
  | { ok: false; code: TaskErrorCode };

/**
 * A room reply, parsed the way settlement parses it: the answer and the
 * proposal it carries are settled independently, so a proposal the contract
 * rejects costs the user the proposal and nothing else.
 *
 * `settlement_room_proposed_action` returns null for a proposal it cannot
 * accept and leaves the reply to post as written. Failing the whole payload
 * here instead produced `malformed_output`, a `needs_review` task, and no
 * message at all -- an asymmetry that was defensible when the union was two
 * bare `{kind}` objects but is not now that it carries free text and a UUID,
 * and the model-facing schema constrains `sourceMessageId` only as
 * `{"type":"string"}` with no format or pattern.
 */
export function parseRoomReplyResult(
  value: unknown,
): RoomReplyResult | undefined {
  const parsed = RoomReplyResultSchema.safeParse(value);
  if (parsed.success) {
    return parsed.data;
  }

  if (
    typeof value !== "object" ||
    value === null ||
    Array.isArray(value) ||
    !("proposedAction" in value)
  ) {
    return undefined;
  }

  const withoutProposal = { ...(value as Record<string, unknown>) };
  delete withoutProposal.proposedAction;
  const retried = RoomReplyResultSchema.safeParse(withoutProposal);
  return retried.success
    ? { ...retried.data, proposedAction: null }
    : undefined;
}

/**
 * The one place a provider's structured output becomes a Meld result: it must
 * parse against the shared contract, and it may only cite identifiers the frozen
 * context manifest actually contained. A citation outside the manifest means the
 * reply refers to content the task was never authorized to see, which is a
 * boundary violation rather than a formatting mistake.
 *
 * The proposal is the one exception, and deliberately so: the database already
 * discards an unsettleable proposal without touching the reply, so the
 * connector matches that rather than escalating.
 */
export function validateRoomReply(
  value: unknown,
  manifest: ContextManifest,
): RoomReplyVerdict {
  const result = parseRoomReplyResult(value);
  if (!result) {
    return { ok: false, code: "malformed_output" };
  }

  if (
    !citesOnlyAuthorizedIds(
      [...result.citedMessageIds, ...result.citedEvidenceIds],
      manifest,
    )
  ) {
    return { ok: false, code: "security_boundary_violated" };
  }

  return { ok: true, result: withSettleableProposal(result, manifest) };
}

/**
 * `citesOnlyAuthorizedIds` never looked at `decision_capture.sourceMessageId`,
 * so a well-formed UUID that is not in the frozen manifest -- the model copying
 * an evidence or decision id that sat right beside the message ids in its
 * prompt -- passed the connector unchanged. `settlement_room_proposed_action`
 * then requires that id to be in `context_manifest_json -> 'messageIds'` and in
 * the Room, and returns null: the reply posted, the proposal vanished, and
 * nothing reported it. The user read "shall I capture that decision?" with no
 * button and no error.
 *
 * Dropped rather than escalated to `security_boundary_violated`: the database
 * treats this as an unusable citation, not a breach, and escalating would cost
 * the user an otherwise perfect answer. The Room membership half of the
 * database's check is not reproducible here -- the connector only ever sees the
 * manifest -- but every id in the manifest is by construction in the Room.
 */
function withSettleableProposal(
  result: RoomReplyResult,
  manifest: ContextManifest,
): RoomReplyResult {
  const action = result.proposedAction;
  if (!action || action.kind !== "decision_capture") {
    return result;
  }
  if (
    action.sourceMessageId === null ||
    manifest.messageIds.has(action.sourceMessageId)
  ) {
    return result;
  }
  return { ...result, proposedAction: null };
}

/**
 * Every id the frozen context contained is citable, whichever citation array
 * the model puts it in. Attachments in particular have no citation array of
 * their own, so a reply reviewing an attached brief cites its id under
 * citedEvidenceIds; that is authorized content, not a boundary breach. An id
 * that is in no set at all is content the task was never shown -- the real
 * violation this guards against.
 */
function citesOnlyAuthorizedIds(
  citedIds: readonly string[],
  manifest: ContextManifest,
): boolean {
  const authorized = new Set<string>([
    ...manifest.messageIds,
    ...manifest.evidenceIds,
    ...manifest.attachmentIds,
    ...manifest.decisionIds,
  ]);
  return citedIds.every((id) => authorized.has(id));
}

/**
 * A model that answers in prose instead of the StructuredOutput tool sometimes
 * expresses the proposed action by appending its bare JSON object on the final
 * line, e.g. `{"kind": "prd_generate"}`. Left in the prose it leaks into the
 * message body and the app never renders the action button. Recover it so the
 * fallback reply carries the real `proposedAction` and clean text.
 *
 * Deliberately conservative: only a *trailing* object that the shared
 * `RoomProposedActionSchema` accepts exactly is recovered. A brace run
 * mid-prose, invalid JSON, an unknown kind, or a field that belongs to another
 * kind is ordinary content and is left as-is.
 */
export function extractTrailingProposedAction(prose: string): {
  response: string;
  proposedAction: RoomProposedAction | null;
} {
  // `[^{}]*` keeps the match to a single, un-nested trailing object — the only
  // shape the marker ever takes — and never swallows earlier prose.
  const match = prose.match(/\s*(\{[^{}]*\})\s*$/);
  if (!match?.[1]) {
    return { response: prose, proposedAction: null };
  }

  let parsed: unknown;
  try {
    parsed = JSON.parse(match[1]);
  } catch {
    return { response: prose, proposedAction: null };
  }

  const action = RoomProposedActionSchema.safeParse(parsed);
  if (!action.success) {
    return { response: prose, proposedAction: null };
  }

  return {
    response: prose.slice(0, match.index).trimEnd(),
    proposedAction: action.data,
  };
}

/**
 * A room reply built straight from the model's own prose when a run ends with
 * no `StructuredOutput` call at all. A model that wrote a full, good answer
 * but never wrapped it in the required tool has still done its job --
 * discarding that answer and leaving the user to guess and retry is strictly
 * worse than posting it plainly, with every optional field at its documented
 * empty default. Only ever attempted for room_reply: the richer PRD schemas
 * need real structure prose cannot safely supply, so any other kind, or prose
 * that is empty once trimmed, yields no fallback.
 */
export function fallbackRoomReplyFromProse(
  proseParts: readonly string[],
  manifest: ContextManifest,
  kind: ExecutableProviderTaskKind = "room_reply",
): RoomReplyResult | undefined {
  if (kind !== "room_reply") {
    return undefined;
  }
  const prose = proseParts.join("\n\n").trim();
  if (prose.length === 0) {
    return undefined;
  }
  const { response: recoveredResponse, proposedAction } =
    extractTrailingProposedAction(prose);
  const response = recoveredResponse.slice(0, 20_000);
  if (response.length === 0) {
    return undefined;
  }
  const verdict = validateRoomReply(
    {
      response,
      citedMessageIds: [],
      citedEvidenceIds: [],
      assumptions: [],
      suggestedNextQuestions: [],
      webSources: [],
      proposedAction,
    },
    manifest,
  );
  return verdict.ok ? verdict.result : undefined;
}

export type TaskResultVerdict =
  | {
      ok: true;
      result:
        | RoomReplyResult
        | PRDDocument
        | PrdSectionAssistEnvelope
        | FlowDocument
        | DesignProfile
        | ReturnType<typeof ScreenEdits.parse>
        | DesignScreenBatch
        | WalyActionResult
        | WalyStepResult
        | WalyDocResult
        | WalyDrawingResult
        | StarRouteResult
        | DesignFlowPlanResult
        | { value: unknown };
    }
  | { ok: false; code: TaskErrorCode; reason?: string };

const MAX_REASON_ISSUES = 3;

/**
 * Meld's own description of why a payload failed its schema: field paths and
 * issue codes only. Zod's messages can echo received values, so they are never
 * used -- a path segment is a schema key or an array index, never model text.
 */
function schemaRejectionReason(error: {
  issues: readonly { path: readonly PropertyKey[]; code: string }[];
}): string {
  return error.issues
    .slice(0, MAX_REASON_ISSUES)
    .map((issue) => `${issue.path.map(String).join(".") || "(root)"} ${issue.code}`)
    .join("; ");
}

function contractVerdict(
  parsed:
    | { success: true; data: WalyActionResult | WalyStepResult | WalyDocResult | WalyDrawingResult | StarRouteResult | DesignFlowPlanResult }
    | { success: false; error: Parameters<typeof schemaRejectionReason>[0] },
): TaskResultVerdict {
  return parsed.success
    ? { ok: true, result: parsed.data }
    : { ok: false, code: "malformed_output", reason: schemaRejectionReason(parsed.error) };
}

/** Validates the structured payload before a provider adapter emits it. */
export function validateTaskResult(
  value: unknown,
  manifest: ContextManifest,
  kind: ExecutableProviderTaskKind = "room_reply",
): TaskResultVerdict {
  if (kind === "room_reply") {
    return validateRoomReply(value, manifest);
  }

  // Waly and Star routing results carry no citations. Each has its own contract
  // schema; without these branches they fell through to the PRD schema below and
  // every correct answer was rejected. The executor parses them again with the
  // same schemas (and applies Star routing's low-confidence rule).
  if (kind === "waly_action") return contractVerdict(WalyActionResultSchema.safeParse(value));
  if (kind === "waly_step") return contractVerdict(WalyStepResultSchema.safeParse(value));
  if (kind === "waly_doc") return contractVerdict(WalyDocResultSchema.safeParse(value));
  if (kind === "waly_drawing") return contractVerdict(WalyDrawingResultSchema.safeParse(value));
  if (kind === "star_route") return contractVerdict(StarRouteResultSchema.safeParse(value));
  if (kind === "design_flow_plan") return contractVerdict(DesignFlowPlanResultSchema.safeParse(value));

  // The adapter sees no selection scope, so it checks only what it can: that
  // the envelope is well formed and cites nothing the task was never shown.
  // The executor re-parses the result against the frozen scope, which is what
  // decides whether a proposal is allowed and which field it may target.
  if (kind === "prd_section_assist") {
    const parsed = PrdSectionAssistEnvelopeSchema.safeParse(value);
    if (!parsed.success) {
      return { ok: false, code: "malformed_output" };
    }
    return citesOnlyAuthorizedIds(
      [...parsed.data.citedMessageIds, ...parsed.data.citedEvidenceIds],
      manifest,
    )
      ? { ok: true, result: parsed.data }
      : { ok: false, code: "security_boundary_violated" };
  }

  if (kind === "prd_section_revise") {
    const parsed = PrdSectionRevisionEnvelopeSchema.safeParse(value);
    return parsed.success
      ? { ok: true, result: parsed.data }
      : { ok: false, code: "malformed_output" };
  }

  if (kind === "user_flow_generate") {
    const parsed = FlowDocumentSchema.safeParse(value);
    return parsed.success
      ? { ok: true, result: parsed.data }
      : { ok: false, code: "malformed_output" };
  }

  if (kind === "design_profile_distill") {
    // Keep the adapter/executor boundary shaped like the model response. The
    // executor is the sole owner of deriving token CSS from this raw profile;
    // returning the final envelope here would make its second parse reject it.
    const parsed = DesignProfileSchema.safeParse(value);
    if (!parsed.success) {
      return { ok: false, code: "malformed_output" };
    }
    // Component html/css is model-authored just like screen markup, so it is
    // scanned through the same screen-safety check before it can reach the
    // shared component stylesheet or render anywhere.
    const hasUnsafeComponent = parsed.data.components.some(
      (component) =>
        (component.html || component.css) &&
        findScreenSafetyViolations({
          markup: component.html ?? "",
          styles: component.css ?? "",
          script: null,
          actions: [],
        } as never).length > 0,
    );
    if (hasUnsafeComponent) {
      return { ok: false, code: "malformed_output" };
    }
    return { ok: true, result: parsed.data };
  }

  if (kind === "design_screen_generate") {
    const patches = ScreenEdits.safeParse(value);
    if (patches.success) return { ok: true, result: patches.data };
    const parsed = DesignScreenBatchSchema.safeParse(canvasFilesAsRecords(value));
    if (!parsed.success) {
      return {
        ok: false,
        code: "malformed_output",
        reason: schemaRejectionReason(parsed.error),
      };
    }
    // Safety findings carry a `detail` quoting the offending markup; only the
    // rule names (Meld's own vocabulary) go into the reason.
    const unsafe = parsed.data.screens.flatMap((screen, index) => {
      const rules = [
        ...new Set(findScreenSafetyViolations(screen).map((f) => f.rule)),
      ];
      return rules.length > 0 ? [`screen ${index + 1}: ${rules.join(", ")}`] : [];
    });
    if (unsafe.length > 0) {
      return {
        ok: false,
        code: "malformed_output",
        reason: `unsafe markup (${unsafe.slice(0, MAX_REASON_ISSUES).join("; ")})`,
      };
    }
    return { ok: true, result: parsed.data };
  }

  const parsed = PRDDocumentSchema.safeParse(value);
  if (!parsed.success) {
    return { ok: false, code: "malformed_output" };
  }
  const citesOutsideContext = parsed.data.decisionHistory.some((item) =>
    item.sourceMessageIds.some((id) => !manifest.messageIds.has(id)),
  );
  if (citesOutsideContext) {
    return { ok: false, code: "security_boundary_violated" };
  }
  return { ok: true, result: parsed.data };
}

/**
 * Whether an agent message is the structured payload rather than prose. With a
 * response schema in force the final message *is* the JSON result, and streaming
 * that to the room as a live preview would show people raw JSON.
 */
export function structuredPayload(text: string): unknown | undefined {
  const trimmed = text.trim();
  if (!trimmed.startsWith("{")) {
    return undefined;
  }
  try {
    const value: unknown = JSON.parse(trimmed);
    return typeof value === "object" && value !== null ? value : undefined;
  } catch {
    return undefined;
  }
}

/** Reads a string field out of an unknown event without trusting its shape. */
export function stringField(value: unknown, ...names: string[]): string {
  if (typeof value !== "object" || value === null) {
    return "";
  }
  const record = value as Record<string, unknown>;
  for (const name of names) {
    const field = record[name];
    if (typeof field === "string") {
      return field;
    }
  }
  return "";
}

export function objectField(
  value: unknown,
  name: string,
): Record<string, unknown> | undefined {
  if (typeof value !== "object" || value === null) {
    return undefined;
  }
  const field = (value as Record<string, unknown>)[name];
  return typeof field === "object" && field !== null
    ? (field as Record<string, unknown>)
    : undefined;
}

export type ParsedOutput =
  | { ok: true; events: readonly Record<string, unknown>[] }
  | { ok: false; code: TaskErrorCode; reason?: string };

/**
 * Turns a provider's stdout into events, refusing anything Meld cannot fully
 * account for: output too large to be a reply, output the runner had to
 * truncate, a line that is not a JSON object, or more events than one turn is
 * allowed. Partial understanding of a provider's output is not a safe basis for
 * posting a message into a room, so each of these aborts the task.
 */
export function parseProviderOutput(result: ProcessResult): ParsedOutput {
  if (
    result.stdoutTruncated ||
    Buffer.byteLength(result.stdout, "utf8") > MAX_PROVIDER_OUTPUT_BYTES
  ) {
    return { ok: false, code: "malformed_output", reason: "reply too large" };
  }

  const lines = result.stdout
    .split("\n")
    .map((line) => line.trim())
    .filter((line) => line.length > 0);

  if (lines.length > MAX_PROVIDER_EVENTS) {
    return { ok: false, code: "malformed_output", reason: "too many reply events" };
  }

  const events: Record<string, unknown>[] = [];
  for (const line of lines) {
    let value: unknown;
    try {
      value = JSON.parse(line);
    } catch {
      return { ok: false, code: "malformed_output", reason: "unreadable reply line" };
    }
    if (typeof value !== "object" || value === null || Array.isArray(value)) {
      return { ok: false, code: "malformed_output", reason: "unreadable reply line" };
    }
    events.push(value as Record<string, unknown>);
  }

  return { ok: true, events };
}
