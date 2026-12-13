import type { AgentReadiness } from "@/features/ai/agent-readiness";
import {
  isTerminalTaskStatus,
  type RoomTaskStatus,
} from "@/features/ai/room-task-status";
import type { RoomMessage } from "@/features/rooms/repository";
import type { RoomConstellation, RoomStarMetadata } from "@/features/rooms/star-types";
import type {
  StreamArtifact,
  StreamMessageRow,
  StreamStar,
  StreamBuild,
  StreamModelChoice,
  StreamSend,
  StreamFlow,
  StreamScreen,
  StreamSnapshot,
} from "./bridge";
import { linkArtifactsToStars } from "./artifact-inventory";
import type { ScreenFeedRow } from "./screen-feed";
import { deriveActivity } from "./stream-activity";

export type StreamSnapshotInput = {
  roomId: string;
  projectId: string;
  currentUser: { id: string; name: string };
  participants: { userId: string; email: string }[];
  messages: RoomMessage[];
  taskStatuses: RoomTaskStatus[];
  readiness: AgentReadiness;
  starMetadata?: RoomStarMetadata[];
  constellations?: RoomConstellation[];
  artifacts?: StreamArtifact[];
  screenRows?: ScreenFeedRow[];
  flowRows?: StreamFlow[];
  buildCodeName?: string | null;
  builds?: StreamBuild[];
};

const NOT_READY_TEXT = {
  no_device: "Connect a device so Orion can answer.",
  offline: "Your connected device is offline.",
  signed_out: "Sign in to your AI tool on your device, then try again.",
  unsupported: "Your AI tool's version isn't supported yet.",
} as const;

function humanName(
  authorId: string | null,
  currentUser: { id: string; name: string },
  participants: { userId: string; email: string }[],
): string {
  if (authorId && authorId === currentUser.id) return currentUser.name;
  const email = participants.find((p) => p.userId === authorId)?.email;
  const local = email?.split("@")[0];
  return local ? local : "Someone";
}

export function buildStreamSnapshot(input: StreamSnapshotInput): StreamSnapshot {
  const sourceByTask = new Map(
    input.taskStatuses.map((task) => [task.taskId, task.sourceMessageId]),
  );
  const messages: StreamMessageRow[] = input.messages.map((message) => {
    const isOrion = message.authorType !== "human";
    return {
      id: message.id,
      authorKind: isOrion ? "orion" : "human",
      authorId: message.authorId,
      authorName: isOrion
        ? "Orion"
        : humanName(message.authorId, input.currentUser, input.participants),
      text: message.body,
      attachments: message.attachments.map((attachment) => ({
        id: attachment.id,
        name: attachment.originalName,
      })),
      createdAt: message.createdAt,
      replyToId:
        isOrion && message.aiTaskId
          ? (sourceByTask.get(message.aiTaskId) ?? null)
          : null,
      delivery: message.delivery,
      taskId: message.aiTaskId,
    };
  });
  const sourceMessages = new Map(input.messages.map((message) => [message.id, message]));
  const metadataByTask = new Map(input.starMetadata?.map((item) => [item.taskId, item]) ?? []);
  // A follow-up stays attached to its Star: its own reply task is not a new Star.
  const followupMessageIds = new Set(input.starMetadata?.flatMap((item) => item.followupMessageIds) ?? []);
  const builds = new Map(input.builds?.map((build) => [build.id, build]));
  const stars: StreamStar[] = input.taskStatuses.flatMap((task) => {
    const build = builds.get(task.taskId);
    if ((task.kind !== "room_reply" && !build) || !task.sourceMessageId) return [];
    if (followupMessageIds.has(task.sourceMessageId)) return [];
    const source = sourceMessages.get(task.sourceMessageId);
    const title = source?.body.trim().replace(/\s+/g, " ").slice(0, 80)
      || source?.attachments[0]?.originalName || "Earlier request";
    const status = build
      ? build.status === "failed" ? "stuck" : build.status === "cancelled" ? "done" : build.status
      : task.status === "completed" || task.status === "cancelled"
      ? "done" as const
      : task.status === "failed" ? "stuck" as const
      : isTerminalTaskStatus(task.status) ? "needs_you" as const : "working" as const;
    const metadata = metadataByTask.get(task.taskId);
    return [{ id: task.taskId, sourceMessageId: task.sourceMessageId, title: metadata?.title ?? title, status,
      constellation: metadata?.constellation ?? null, createdAt: task.createdAt,
      followupMessageIds: metadata?.followupMessageIds ?? [], ...(build ? { build: { ...build, step: build.status === "done" ? "Completed"
        : build.status === "failed" ? "Build failed" : build.status === "cancelled" ? "Cancelled" : build.step } } : {}) }];
  });

  let send: StreamSend;
  let choices: StreamModelChoice[] = [];
  let defaultProvider: string | null = null;
  if (input.readiness.ready) {
    send = { canSend: true };
    defaultProvider = input.readiness.defaultProvider;
    choices = input.readiness.providers.map((entry) => ({
      provider: entry.provider,
      models: entry.models ?? [],
      defaultModel: entry.defaultModel ?? null,
    }));
  } else {
    send = { canSend: false, reason: NOT_READY_TEXT[input.readiness.reason] };
  }

  // A screen belongs to the Star its proposing reply belongs to (as a Star's own
  // reply or as the reply to one of its follow-ups).
  const starByMessage = new Map<string, string>();
  for (const star of stars) {
    starByMessage.set(star.sourceMessageId, star.id);
    for (const followup of star.followupMessageIds) starByMessage.set(followup, star.id);
  }
  const starIds = new Set(stars.map((star) => star.id));
  const starForMessage = (messageId: string | null | undefined): string | null => {
    const message = messageId ? messages.find((m) => m.id === messageId) : null;
    if (!message?.taskId) return null;
    if (starIds.has(message.taskId)) return message.taskId;
    const source = sourceByTask.get(message.taskId);
    return source ? starByMessage.get(source) ?? null : null;
  };

  const designTasks = new Map(input.taskStatuses
    .filter((task) => task.kind === "design_screen_generate")
    .map((task) => [task.taskId, task]));
  // Empty flow placeholders have no active generation and stay out of chat.
  const screens: StreamScreen[] = (input.screenRows ?? []).flatMap((row): StreamScreen[] => {
    const task = row.generationTaskId ? designTasks.get(row.generationTaskId) : null;
    const state = row.state === "built" ? "built"
      : task?.status === "failed" || task?.status === "cancelled" ? "failed"
      : task && !isTerminalTaskStatus(task.status) ? "building" : null;
    if (!state) return [];
    return [{
    id: row.id,
    name: row.name,
    state,
    versionId: row.currentVersionId,
    formFactor: row.formFactor,
    createdAt: row.createdAt,
    updating: row.updating,
    starId: starForMessage(row.sourceMessageId),
    screenKey: row.screenKey ?? null,
    links: row.links ?? [],
    }];
  });
  const activity = deriveActivity(input.taskStatuses, stars, screens);

  return {
    roomId: input.roomId,
    projectId: input.projectId,
    currentUserId: input.currentUser.id,
    currentUserName: input.currentUser.name,
    orionBusy: input.taskStatuses.some((task) => !isTerminalTaskStatus(task.status)),
    send,
    defaultProvider,
    choices,
    messages,
    stars,
    ...(input.buildCodeName ? { buildCodeName: input.buildCodeName } : {}),
    artifacts: linkArtifactsToStars(input.artifacts ?? [], stars, messages),
    screens,
    flows: input.flowRows ?? [],
    activity,
    constellations: input.constellations?.map((item) => item.name) ?? [],
  };
}
