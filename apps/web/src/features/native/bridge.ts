import type { WalyDocStatus } from "@/features/rooms/waly-doc";
import type { DesignFlowStart, DesignFlowStatus } from "@/features/design/design-flow-generation";
import type { StoredFlowPlan } from "@meld/contracts";
import type { ApprovalRequest, BuildStatus, ChangedFile, RouteIntent, WalyActionResult, WalyStepResult } from "@meld/contracts";
import type { LiveEngineHandlers } from "./native-live-engine";

export type NativeMessage =
  | { v: 1; type: "ready"; workspaceId: string | null }
  | { v: 1; type: "notify"; title: string; body: string; path: string }
  | { v: 1; type: "shelfConnectCode"; code: string }
  | { v: 1; type: "shelfConnectFailed"; message: string }
  | ({ v: 1; type: "frame" } & FrameSnapshot)
  | ({ v: 1; type: "stream" } & StreamSnapshot)
  | ScreenDocumentMessage;

export type FrameActivityEntry = {
  id: string;
  state: "working" | "needs_you";
  label: string;
};

export type FrameTodoStage = "todo" | "in_progress" | "done";
export type FrameTodo = {
  id: string;
  projectId: string | null;
  text: string;
  stage: FrameTodoStage;
  position: number;
};

// What the native Orion frame (SwiftUI sidebar + project tabs) needs to draw
// itself. Posted whenever the page's data or address changes.
export type FrameSnapshot = {
  workspaceId: string;
  // The page's address relative to the site, e.g. "/<ws>/rooms/<id>?tab=prd".
  path: string;
  projects: { id: string; name: string; icon: string; color: string }[];
  tabs: { id: string; projectId: string; name: string; createdAt: string }[];
  hasTasteUpdates: boolean;
  todos: FrameTodo[];
  // Idle entries are omitted; absence means idle.
  activity: { projects: FrameActivityEntry[]; tabs: FrameActivityEntry[] };
};

// One chat line for the native stream.
export type StreamMessageRow = {
  id: string;
  authorKind: "human" | "orion";
  authorId: string | null;
  authorName: string;
  text: string;
  attachments: { id: string; name: string }[];
  createdAt: string;
  // For an Orion reply: the message it answers (drives the quoted-reply line).
  replyToId: string | null;
  delivery: "sending" | "persisted" | "failed";
  taskId: string | null;
};

export type StreamBuild = {
  id: string;
  status: BuildStatus;
  step: string | null;
  branch: string | null;
  reply: string | null;
  changedFiles: ChangedFile[];
  approval: ApprovalRequest | null;
  offline: boolean;
};

export type StreamStar = {
  id: string;
  sourceMessageId: string;
  title: string;
  status: "working" | "needs_you" | "stuck" | "done";
  constellation: string | null;
  createdAt: string;
  followupMessageIds: string[];
  build?: StreamBuild;
};

export type StreamArtifact = {
  id: string;
  kind: "prd" | "prototype" | "screen" | "inspiration" | "file";
  title: string;
  href: string | null;
  previewUrl?: string | null;
  mimeType?: string | null;
  starId: string | null;
  sourceMessageId?: string | null;
  createdAt: string | null;
};

/** One button on a screen that opens another screen, by that screen's key. */
export type StreamScreenLink = { label: string; targetKey: string };

export type StreamScreen = {
  id: string; name: string; state: "building" | "built" | "failed";
  versionId: string | null; formFactor: "mobile" | "tablet" | "desktop";
  createdAt: string; updating: boolean;
  /** The Star whose reply asked for this screen, when known. */
  starId?: string | null;
  /** The key other screens' buttons use to open this one, when it has one. */
  screenKey: string | null;
  /** Where this screen's buttons lead (at most 40). */
  links: StreamScreenLink[];
};

/** A stored flow (design_flows row). Part 1 draws it as a flow card. */
export type StreamFlow = {
  id: string;
  name: string;
  kind: "design" | "site";
  status: "planning" | "building" | "ready" | "failed";
  starId: string | null;
  plan: StoredFlowPlan;
};

export type StreamActivityPhase =
  "reading" | "replying" | "designing" | "offline" | "needs_signin" | "limit_reached" | "failed";

export type StreamActivity = {
  taskId: string; starId: string | null; phase: StreamActivityPhase; screenName: string | null;
  retryable?: boolean;
};

export type ScreenDocumentMessage = {
  v: 1; type: "screen"; roomId: string; screenId: string; versionId: string;
  formFactor: StreamScreen["formFactor"]; html: string;
};

export type StreamModelChoice = {
  provider: string;
  models: string[];
  defaultModel: string | null;
};

export type StreamSend = { canSend: true } | { canSend: false; reason: string };

// What the native project screen needs to draw one project's chat. Posted
// whenever the room's messages, Orion's task state or readiness change.
export type StreamSnapshot = {
  roomId: string;
  projectId: string;
  currentUserId: string;
  currentUserName: string;
  orionBusy: boolean;
  send: StreamSend;
  defaultProvider: string | null;
  choices: StreamModelChoice[];
  messages: StreamMessageRow[];
  stars: StreamStar[];
  buildCodeName?: string | null;
  artifacts: StreamArtifact[];
  screens: StreamScreen[];
  flows: StreamFlow[];
  activity: StreamActivity[];
  constellations: string[];
};

// What the native composer can ask the page to do. Registered separately from
// FrameHandlers (window.__orionStream) so the two registrations never replace
// each other.
export type WalyDesignStatus =
  | { status: "queued"; taskId: string }
  | { status: "pending" }
  | { status: "ready"; screenId: string; promoted: boolean; versionId: string }
  | { status: "error"; message: string };

export type WalyDrawingStatus =
  | { status: "queued"; taskId: string }
  | { status: "pending" }
  | { status: "saved" }
  | { status: "error"; message: string };

export type StreamHandlers = {
  startDrawing?: (input: { roomId: string; instruction: string }) => Promise<WalyDrawingStatus>;
  readBoard?: (input: { roomId: string }) => Promise<string>;
  saveBoard?: (input: { roomId: string; expectedRevision: number; document: string }) => Promise<string>;
  walyDrawingResult?: (input: { roomId: string; taskId: string }) => Promise<string>;
  live?: LiveEngineHandlers;
  walyDoc?: (input: { roomId: string; request: string; project: string; current?: { title: string; markdown: string; html?: string } }) => Promise<WalyDocStatus>;
  walyDocStatus?: (input: { roomId: string; taskId: string }) => Promise<WalyDocStatus>;
  designScreen?: (input: { roomId: string; instruction: string; name?: string; screenId?: string; editContext?: import("@meld/contracts").ScreenEditContext; requestType?: string; variationCount?: number }) => Promise<WalyDesignStatus>;
  designStatus?: (input: { roomId: string; taskId: string }) => Promise<WalyDesignStatus>;
  designVersions?: (input: { roomId: string }) => Promise<{ id: string; versionId: string }[]>;
  designFlow?: (input: { roomId: string; instruction: string; docTitle?: string; docText?: string }) => Promise<DesignFlowStart>;
  designFlowStatus?: (input: { roomId: string; flowId: string }) => Promise<DesignFlowStatus>;
  walyAction?: (input: { roomId: string; transcript: string; context: string }) => Promise<"site_to_canvas" | "ask" | "fallback" | WalyActionResult>;
  walyStep?: (input: {
    roomId: string;
    request: string;
    snapshot: string;
    history: { tool: string; ok: boolean; detail: string }[];
  }) => Promise<WalyStepResult | null>;
  route: (input: {
    roomId: string; body: string; providerOverride?: string;
    stars: { id: string; title: string }[];
  }) => Promise<FrameResult>;
  linkBuildCode?: (input: {
    roomId: string; deviceId?: string; provider?: string;
    target: { kind: "folder"; localSelectionId: string } | { kind: "github" | "new_github"; repository: string };
  }) => Promise<FrameResult>;
  answerBuildApproval?: (input: { roomId: string; starTaskId: string; requestId: string; decision: "accept" | "decline" }) => Promise<FrameResult>;
  saveSiteFlows?: (input: { roomId: string; starId: string; flows: unknown }) => Promise<{ status: "saved" } | { status: "error" }>;
  retryDesignProposal: (input: { roomId: string; messageId: string }) => Promise<FrameResult>;
  post: (input: {
    roomId: string;
    body: string;
    providerOverride?: string;
    modelOverride?: string;
    attachmentIds?: string[];
    starTaskId?: string;
    starTitle?: string;
    build?: boolean;
  }) => Promise<FrameResult>;
  stage: (input: { roomId: string; name: string; mimeType: string; base64: string }) => Promise<FrameResult>;
  discard: (input: { roomId: string; attachmentId: string }) => Promise<FrameResult>;
  renameStar: (input: { roomId: string; taskId: string; title: string }) => Promise<FrameResult>;
  setMessageStars: (input: { roomId: string; messageId: string; taskId: string | null;
    title: string | null; mode: "move" | "add" | "own" }) => Promise<FrameResult>;
  setStarConstellation: (input: { roomId: string; taskId: string; title: string; name: string | null }) => Promise<FrameResult>;
  renameConstellation: (input: { roomId: string; currentName: string; nextName: string }) => Promise<FrameResult>;
};

export type FrameResult =
  | { status: "ok"; path?: string }
  | { status: "route"; decision: "continue" | "new" | "ask"; starTaskId: string | null; title: string | null; intent: RouteIntent }
  | { status: "error"; message: string };

// What the native frame can ask the page to do. The page runs these through
// the same server actions the web UI uses, so sign-in and permissions apply
// unchanged. Each call resolves to a FrameResult; "path" is where to go next.
export type FrameHandlers = {
  navigate: (path: string) => FrameResult;
  createProject: (input: { name: string; color?: string; icon?: string }) => Promise<FrameResult>;
  createTab: (projectId: string) => Promise<FrameResult>;
  renameProject: (projectId: string, name: string) => Promise<FrameResult>;
  deleteProject: (projectId: string) => Promise<FrameResult>;
  saveTodo: (input: Omit<FrameTodo, "stage">) => Promise<FrameResult>;
  moveTodos: (ids: string[], stage: FrameTodoStage) => Promise<FrameResult>;
  deleteTodos: (ids: string[]) => Promise<FrameResult>;
  setTimeZone: (zone: string) => Promise<FrameResult>;
};

export type NativeHandlers = { requestShelfConnect: () => void };

type MessageHandler = { postMessage: (message: NativeMessage) => void };
type BridgeWindow = Window & {
  webkit?: { messageHandlers?: { orion?: MessageHandler } };
  __orionNative?: NativeHandlers;
  __orionFrame?: FrameHandlers;
  __orionStream?: StreamHandlers;
};

function bridgeWindow(): BridgeWindow | null {
  return typeof window === "undefined" ? null : (window as BridgeWindow);
}

export function postToNative(message: NativeMessage): void {
  try {
    bridgeWindow()?.webkit?.messageHandlers?.orion?.postMessage(message);
  } catch {
    // The app may be mid-reload; a lost notice is harmless.
  }
}

export function registerNativeHandlers(handlers: NativeHandlers): () => void {
  const target = bridgeWindow();
  if (!target) return () => {};
  target.__orionNative = handlers;
  return () => {
    if (target.__orionNative === handlers) delete target.__orionNative;
  };
}

export function registerFrameHandlers(handlers: FrameHandlers): () => void {
  const target = bridgeWindow();
  if (!target) return () => {};
  target.__orionFrame = handlers;
  return () => {
    if (target.__orionFrame === handlers) delete target.__orionFrame;
  };
}

export function registerStreamHandler(handlers: StreamHandlers): () => void {
  const target = bridgeWindow();
  if (!target) return () => {};
  target.__orionStream = handlers;
  return () => {
    if (target.__orionStream === handlers) delete target.__orionStream;
  };
}
