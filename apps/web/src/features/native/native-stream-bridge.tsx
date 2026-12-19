"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import type { AgentReadiness } from "@/features/ai/agent-readiness";
import type { WalyRequestType } from "@meld/contracts";
import {
  RoomTaskStatusPoller,
  isTerminalTaskStatus,
  type RoomTaskStatus,
} from "@/features/ai/room-task-status";
import { discardStagedRoomAttachment, listRoomTaskStatuses, postMessage, stageRoomAttachment } from "@/features/rooms/actions";
import { listRoomStarMetadata, renameRoomConstellation, renameRoomStar, setRoomMessageStars, setRoomStarConstellation } from "@/features/rooms/star-actions";
import { enqueueCodeLink, readRoomBuilds, respondToBuildApproval, sendBuildMessage } from "@/features/rooms/build-actions";
import { readWalyDoc, startWalyDoc } from "@/features/rooms/waly-doc";
import { readWalyDrawing, startWalyDrawing } from "@/features/rooms/waly-drawing";
import { routeWalyAction } from "@/features/rooms/waly-action";
import { routeWalyStep } from "@/features/rooms/waly-step";
import { routeMessageToStar } from "@/features/rooms/star-route-actions";
import type { RoomConstellation, RoomStarMetadata } from "@/features/rooms/star-types";
import { reconcileMessage } from "@/features/rooms/reconcile-message";
import type { RoomMessage } from "@/features/rooms/repository";
import { generateDesignScreen, getDesignScreenGeneration, listRoomDesignScreens } from "@/features/design/design-screen-generation";
import { generateDesignFlow, getDesignFlowStatus } from "@/features/design/design-flow-generation";
import { dismissMessageProposal } from "@/features/rooms/proposals";
import { loadRoomScreen } from "@/features/canvas-excalidraw/load-screen";
import { readRoomExcalidrawBoard, saveRoomExcalidrawBoard } from "@/features/canvas-excalidraw/room-board-actions";
import { createCompilerLease } from "@/features/canvas-excalidraw/live/compiler-lease";
import { loadRuntimeBundle } from "@/features/canvas-excalidraw/live/runtime-bundle";
import { createScreenCompiler } from "@/features/canvas-excalidraw/live/screen-compiler";
import { createCanvasScreen, saveScreenVersion } from "@/features/design/canvas-screen-source";
import { fetchLiveFlow, fetchLiveScreen } from "./fetch-live-screen";
import { nameCanvasScreen } from "@/features/design/canvas-screen-name";
import { saveSiteFlows } from "@/features/design/site-flows";
import { buildFramePreviewDoc } from "@/features/canvas/screen-preview-doc";
import { previewChromeCss, previewTheme } from "@/features/canvas-next/preview-theme";
import {
  subscribeToDevelopmentRoom,
  subscribeToProductionRoom,
} from "@/features/rooms/room-message-subscription";
import {
  postToNative,
  registerStreamHandler,
  type FrameResult,
  type StreamArtifact,
  type StreamFlow,
} from "./bridge";
import { createBoardHandlers } from "./native-board-handlers";
import { createLiveEngine } from "./native-live-engine";
import { buildStreamSnapshot } from "./stream-snapshot";
import { parseDesignMention } from "./design-intent";
import { listRoomScreenFeed, type ScreenFeedRow } from "./screen-feed";
import { listRoomFlowFeed } from "./flow-feed";

const SEND_FAILED = {
  status: "error",
  message: "Orion couldn't send that right now. Try again.",
} as const satisfies FrameResult;
const EMPTY_ARTIFACTS: StreamArtifact[] = [];

/**
 * Invisible. Inside the Orion Mac app the project's chat is drawn natively;
 * this keeps the room's messages and Orion's task state fresh (the same
 * realtime subscription and status poller the web chat uses), posts them to
 * the app, and sends what the native composer types as a Product Agent
 * message through the existing `postMessage` action.
 */
export function NativeStreamBridge({
  roomId,
  projectId,
  currentUser,
  participants,
  initialMessages,
  realtimeMode,
  readiness,
  artifacts = EMPTY_ARTIFACTS,
}: {
  roomId: string;
  projectId: string;
  currentUser: { id: string; name: string };
  participants: { userId: string; email: string }[];
  initialMessages: RoomMessage[];
  realtimeMode: "production" | "development-poll";
  readiness: AgentReadiness;
  artifacts?: StreamArtifact[];
}) {
  const [messages, setMessages] = useState<RoomMessage[]>(initialMessages);
  const [taskStatuses, setTaskStatuses] = useState<RoomTaskStatus[]>([]);
  const [serverStarMetadata, setStarMetadata] = useState<RoomStarMetadata[]>([]);
  // Follow-ups sent from this window are known to belong to their Star at once.
  // The server's Star list only catches up on the next refresh, and until then
  // the message would flash in the main chat before moving into its Star.
  const [localFollowups, setLocalFollowups] = useState<Record<string, { taskId: string; title: string }>>({});
  // Sends still in flight from a Star, by clientId: realtime can deliver the message before
  // the send returns its id, and it must show inside its Star from the first frame.
  const [pendingStarSends, setPendingStarSends] = useState<Record<string, { taskId: string; title: string }>>({});
  const [constellations, setConstellations] = useState<RoomConstellation[]>([]);
  const [buildState, setBuildState] = useState<Awaited<ReturnType<typeof readRoomBuilds>> | null>(null);
  const [screenRows, setScreenRows] = useState<ScreenFeedRow[]>([]);
  const [flowRows, setFlowRows] = useState<StreamFlow[]>([]);
  const [failedDesignProposalId, setFailedDesignProposalId] = useState<string | null>(null);
  const latestTaskStatuses = useRef<RoomTaskStatus[]>([]);
  const pollerRef = useRef<RoomTaskStatusPoller | null>(null);
  const handledDesignRef = useRef(new Set<string>());
  const designAttemptsRef = useRef(new Map<string, number>());
  const postedDocsRef = useRef(new Set<string>());

  const reconcile = useCallback((incoming: RoomMessage) => {
    setMessages((current) => reconcileMessage(current, incoming));
  }, []);
  const refreshBuilds = useCallback(async () => {
    try { setBuildState(await readRoomBuilds(roomId)); } catch { /* Chat still works while build state is unavailable. */ }
  }, [roomId]);
  useEffect(() => {
    let current = true;
    readRoomBuilds(roomId).then((state) => { if (current) setBuildState(state); }).catch(() => { /* Chat still works while build state is unavailable. */ });
    return () => { current = false; };
  }, [roomId]);
  const refreshStars = useCallback(async () => {
    try {
      const data = await listRoomStarMetadata(roomId);
      setStarMetadata(data.stars);
      setConstellations(data.constellations);
    } catch { /* Task status remains visible if metadata is unavailable. */ }
  }, [roomId]);
  const refreshScreens = useCallback(async () => {
    try { setScreenRows(await listRoomScreenFeed(roomId)); } catch { /* The chat remains available. */ }
  }, [roomId]);
  const refreshFlows = useCallback(async () => {
    try { setFlowRows(await listRoomFlowFeed(roomId)); } catch { /* Flow cards wait for the next poll. */ }
  }, [roomId]);

  useEffect(() => {
    const unsubscribe =
      realtimeMode === "development-poll"
        ? subscribeToDevelopmentRoom(roomId, reconcile, () => {})
        : subscribeToProductionRoom(roomId, reconcile);
    return unsubscribe;
  }, [realtimeMode, roomId, reconcile]);

  useEffect(() => {
    const poller = new RoomTaskStatusPoller({
      fetchStatuses: () => listRoomTaskStatuses(roomId),
      onStatuses: (statuses) => { latestTaskStatuses.current = statuses; setTaskStatuses(statuses); void refreshStars(); void refreshScreens(); void refreshFlows(); void refreshBuilds(); },
      // A failed read (for example revoked access) stops the poll; the chat
      // keeps working and replies still arrive over the subscription.
      onError: () => {},
    });
    pollerRef.current = poller;
    poller.start();
    return () => {
      poller.stop();
      pollerRef.current = null;
    };
  }, [roomId, refreshStars, refreshScreens, refreshFlows, refreshBuilds]);

  useEffect(() => {
    const processProposals = () => { for (const message of messages) {
      const action = message.proposedAction;
      if (!action || action.kind !== "design_screen" || handledDesignRef.current.has(message.id)) continue;
      if ((designAttemptsRef.current.get(message.id) ?? 0) >= 3) continue;
      handledDesignRef.current.add(message.id);
      designAttemptsRef.current.set(message.id, (designAttemptsRef.current.get(message.id) ?? 0) + 1);
      void (async () => {
        const failed = () => {
          handledDesignRef.current.delete(message.id);
          if ((designAttemptsRef.current.get(message.id) ?? 0) >= 3) setFailedDesignProposalId(message.id);
        };
        try {
          const result = await generateDesignScreen({
            roomId,
            proposalMessageId: message.id,
            instruction: action.instruction,
          });
          if (result.status === "queued") {
            setFailedDesignProposalId((current) => current === message.id ? null : current);
            void refreshScreens();
            pollerRef.current?.notifyQueued();
            await dismissMessageProposal(message.id).catch(() => {});
          } else {
            failed();
          }
        } catch { failed(); }
      })();
    }};
    processProposals();
    const retry = setInterval(processProposals, 5000);
    return () => clearInterval(retry);
  }, [messages, roomId, refreshScreens]);

  const starMetadata = useMemo(() => {
    const byTask = new Map(serverStarMetadata.map((item) => [item.taskId, item]));
    const pending = messages.flatMap((m) => pendingStarSends[m.clientId] ? [[m.id, pendingStarSends[m.clientId]] as const] : []);
    for (const [messageId, { taskId, title }] of [...Object.entries(localFollowups), ...pending]) {
      const item = byTask.get(taskId) ?? { taskId, title, constellation: null, followupMessageIds: [] };
      byTask.set(taskId, item.followupMessageIds.includes(messageId)
        ? item
        : { ...item, followupMessageIds: [...item.followupMessageIds, messageId] });
    }
    return [...byTask.values()];
  }, [serverStarMetadata, localFollowups, messages, pendingStarSends]);

  const snapshot = useMemo(() => {
    const built = buildStreamSnapshot({
        roomId,
        projectId,
        currentUser,
        participants,
        messages,
        taskStatuses,
        starMetadata,
        constellations,
        artifacts,
        screenRows,
        flowRows,
        builds: buildState?.stars,
        buildCodeName: buildState?.link?.displayName,
        readiness,
    });
    return failedDesignProposalId
      ? { ...built, activity: [...built.activity, { taskId: failedDesignProposalId, starId: null, phase: "failed" as const, screenName: null, retryable: true }] }
      : built;
  },
    [roomId, projectId, currentUser, participants, messages, taskStatuses, starMetadata, constellations, artifacts, screenRows, flowRows, readiness, failedDesignProposalId, buildState],
  );

  // Screen keys for the live engine's flows, kept current with the stream. A map, not a ref, so the
  // engine made once below can read it later without reading a ref during render.
  const [screenKeys] = useState(() => new Map<string, string>());
  useEffect(() => {
    screenKeys.clear();
    for (const screen of snapshot.screens) if (screen.screenKey) screenKeys.set(screen.id, screen.screenKey);
    postToNative({ v: 1, type: "stream", ...snapshot });
  }, [snapshot, screenKeys]);

  useEffect(() => {
    for (const screen of snapshot.screens) {
      if (screen.state !== "built" || !screen.versionId) continue;
      const key = `${screen.id}:${screen.versionId}`;
      if (postedDocsRef.current.has(key)) continue;
      postedDocsRef.current.add(key);
      void (async () => {
        try {
          const loaded = await loadRoomScreen(roomId, screen.id);
          if (!loaded) throw new Error("missing screen");
          const html = buildFramePreviewDoc(loaded, previewTheme(getComputedStyle(document.body)), previewChromeCss);
          if (!html) throw new Error("missing preview");
          postToNative({ v: 1, type: "screen", roomId, screenId: screen.id,
            versionId: screen.versionId!, formFactor: screen.formFactor, html });
        } catch { postedDocsRef.current.delete(key); }
      })();
    }
  }, [snapshot.screens, roomId]);

  // Made once per room, not inside the effect below: that effect runs again on every
  // chat message, and the engine's open screens (and their unsaved edits) must survive it.
  const live = useMemo(() => {
    // The worker compiler, as the web Canvas uses. The inline one would put Babel in this page's bundle.
    const compiler = createScreenCompiler();
    return {
      lease: createCompilerLease(compiler),
      engine: createLiveEngine(roomId, {
        readFlow: (ids) => fetchLiveFlow(roomId, ids),
        screenKey: (id) => screenKeys.get(id) ?? null,
        readLive: (boardScreenId) => fetchLiveScreen(roomId, boardScreenId),
        saveScreenVersion: async (input) => {
          const result = await saveScreenVersion(input);
          if (result.status === "saved") void refreshScreens();
          return result;
        },
        paste: { create: createCanvasScreen },
        nameScreen: nameCanvasScreen,
        compiler,
        runtimeBundle: loadRuntimeBundle,
      }),
    };
  }, [roomId, refreshScreens, screenKeys]);
  useEffect(() => {
    live.lease.retain();
    return () => live.lease.release(live.engine.settle());
  }, [live]);

  useEffect(() => {
    return registerStreamHandler({
      ...createBoardHandlers(roomId, { read: readRoomExcalidrawBoard, save: saveRoomExcalidrawBoard, readWalyDrawing }),
      live: live.engine,
      startDrawing: (input) => input.roomId === roomId ? startWalyDrawing(input) : Promise.resolve(SEND_FAILED),
      walyDoc: (input) => input.roomId === roomId ? startWalyDoc(input) : Promise.resolve(SEND_FAILED),
      walyDocStatus: (input) => input.roomId === roomId ? readWalyDoc(roomId, input.taskId) : Promise.resolve(SEND_FAILED),
      walyAction: (input) => input.roomId === roomId ? routeWalyAction(input) : Promise.resolve("fallback"),
      walyStep: (input) => input.roomId === roomId ? routeWalyStep(input) : Promise.resolve(null),
      designScreen: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        if (input.screenId && !(await listRoomDesignScreens(roomId)).some(
          (screen) => screen.id === input.screenId && screen.state === "built",
        )) return { status: "error", message: "That design screen is no longer available in this project." };
        const { instruction, name, screenId, editContext, requestType, variationCount } = input;
        const result = await generateDesignScreen({
          roomId, instruction, name, screenId, editContext,
          ...(requestType ? { requestType: requestType as WalyRequestType } : {}),
          ...(variationCount ? { variationCount } : {}),
        });
        if (result.status === "queued") {
          pollerRef.current?.notifyQueued();
          void refreshScreens();
        }
        return result;
      },
      designVersions: async (input) => {
        if (input.roomId !== roomId) return [];
        const rows = await listRoomScreenFeed(roomId);
        setScreenRows(rows);
        return rows.flatMap((row) => (row.currentVersionId ? [{ id: row.id, versionId: row.currentVersionId }] : []));
      },
      designStatus: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        const task = latestTaskStatuses.current.find((item) => item.taskId === input.taskId && item.kind === "design_screen_generate");
        if (!task) return { status: "pending" };
        if (task.status !== "completed" && isTerminalTaskStatus(task.status)) {
          return { status: "error", message: "The design couldn’t be finished. Check your connected agent and try again." };
        }
        const result = await getDesignScreenGeneration(input.taskId);
        if (result && !result.versionId && task.status === "completed") {
          // Versions are written in the same transaction that completes the
          // task, so a completed task with none produced nothing usable (an
          // all-skipped batch, or a markup-only rewrite of a Canvas screen).
          return { status: "error", message: "The design finished without a usable screen. Try again." };
        }
        if (!result?.versionId) return { status: "pending" };
        await refreshScreens();
        return { status: "ready", screenId: result.screenId, promoted: result.promoted === true, versionId: result.versionId };
      },
      designFlow: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        const result = await generateDesignFlow(input);
        if (result.status === "queued") {
          pollerRef.current?.notifyQueued();
          void refreshFlows();
        }
        return result;
      },
      designFlowStatus: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        const result = await getDesignFlowStatus(input);
        if (result.status !== "planning") {
          void refreshFlows();
          void refreshScreens();
        }
        return result;
      },
      route: async (input) => {
        if (input.roomId !== roomId) return { status: "route", decision: "new", starTaskId: null, title: null, intent: "answer" };
        const result = await routeMessageToStar(input);
        return { status: "route", ...result };
      },
      linkBuildCode: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        try {
          await enqueueCodeLink(input);
          pollerRef.current?.notifyQueued();
          return { status: "ok" };
        } catch {
          return { status: "error", message: "Could not link that repository on your Mac." };
        }
      },
      answerBuildApproval: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        try {
          await respondToBuildApproval(input);
          pollerRef.current?.notifyQueued();
          return { status: "ok" };
        } catch {
          return { status: "error", message: "That approval is no longer available." };
        }
      },
      saveSiteFlows: async (input) => {
        if (input.roomId !== roomId) return { status: "error" };
        const result = await saveSiteFlows(input);
        // The poller re-reads the room's flows, so the new cards arrive without waiting for the next tick.
        if (result.status === "saved") pollerRef.current?.notifyQueued();
        return result;
      },
      retryDesignProposal: async (input) => {
        if (input.roomId !== roomId || !messages.some((m) => m.id === input.messageId && m.proposedAction?.kind === "design_screen")) return SEND_FAILED;
        designAttemptsRef.current.delete(input.messageId);
        handledDesignRef.current.delete(input.messageId);
        setFailedDesignProposalId(null);
        return { status: "ok" };
      },
      post: async (input) => {
        const body = input.body.trim();
        if (input.roomId !== roomId || (body.length === 0 && !input.attachmentIds?.length)) return SEND_FAILED;
        try {
          if (input.build) {
            if (input.attachmentIds?.length) return { status: "error", message: "Send a text prompt to start a build." };
            const result = await sendBuildMessage({
              roomId, body, clientId: crypto.randomUUID(), starTaskId: input.starTaskId ?? undefined,
              provider: input.providerOverride ?? undefined, model: input.modelOverride ?? undefined,
            });
            if (result.status === "link_required") return { status: "error", message: "Link your project’s code first." };
            pollerRef.current?.notifyQueued();
            void refreshBuilds();
            return { status: "ok" };
          }
          const designBrief = !input.starTaskId && !input.attachmentIds?.length ? parseDesignMention(body) : null;
          if (designBrief) {
            const built = await generateDesignScreen({ roomId, instruction: designBrief });
            if (built.status !== "queued") return { status: "error", message: built.message };
            void refreshScreens();
            pollerRef.current?.notifyQueued();
            return { status: "ok" };
          }
          const clientId = crypto.randomUUID();
          const dropPending = () => setPendingStarSends((current) => {
            const next = { ...current };
            delete next[clientId];
            return next;
          });
          if (input.starTaskId) {
            const pending = { taskId: input.starTaskId, title: input.starTitle ?? "Earlier request" };
            setPendingStarSends((current) => ({ ...current, [clientId]: pending }));
          }
          let result: Awaited<ReturnType<typeof postMessage>>;
          try {
            result = await postMessage({
            roomId,
            clientId,
            body,
            mentionedUserIds: [],
            mentionsProductAgent: true,
            agentKind: "product",
            providerOverride: (input.providerOverride ?? undefined) as never,
            modelOverride: (input.modelOverride ?? undefined) as never,
            attachmentIds: input.attachmentIds?.length ? input.attachmentIds : undefined,
            starFollowupOfTaskId: input.starTaskId,
            });
          } catch (error) {
            dropPending();
            throw error;
          }
          if (input.starTaskId) {
            const starTaskId = input.starTaskId;
            setLocalFollowups((current) => ({
              ...current,
              [result.message.id]: { taskId: starTaskId, title: input.starTitle ?? "Earlier request" },
            }));
            dropPending();
          }
          reconcile(result.message);
          pollerRef.current?.notifyQueued();
          void refreshStars();
          window.setTimeout(() => { void refreshStars(); }, 20_000);
          if (result.agentTask.status === "retryable_error") {
            return { status: "error", message: result.agentTask.message };
          }
          return { status: "ok" };
        } catch {
          return SEND_FAILED;
        }
      },
      stage: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        try {
          const bytes = Uint8Array.from(atob(input.base64), (character) => character.charCodeAt(0));
          const file = new File([bytes], input.name, { type: input.mimeType });
          const formData = new FormData();
          formData.append("roomId", roomId);
          formData.append("file", file);
          const attachment = await stageRoomAttachment(formData);
          return { status: "ok", path: `/staged/${attachment.id}` };
        } catch {
          return { status: "error", message: "Could not add that file. Try again." };
        }
      },
      discard: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        try {
          await discardStagedRoomAttachment(input);
          return { status: "ok" };
        } catch {
          return { status: "error", message: "Could not remove that file." };
        }
      },
      renameStar: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        try {
          await renameRoomStar(input);
          await refreshStars();
          return { status: "ok" };
        } catch { return { status: "error", message: "Could not rename Star." }; }
      },
      setMessageStars: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        try {
          await setRoomMessageStars(input);
          await refreshStars();
          setLocalFollowups((current) => {
            const next = { ...current };
            delete next[input.messageId];
            return next;
          });
          return { status: "ok" };
        } catch { return { status: "error", message: "Could not change message Star." }; }
      },
      setStarConstellation: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        try {
          await setRoomStarConstellation(input);
          await refreshStars();
          return { status: "ok" };
        } catch { return { status: "error", message: "Could not move Star." }; }
      },
      renameConstellation: async (input) => {
        if (input.roomId !== roomId) return SEND_FAILED;
        try {
          await renameRoomConstellation(input);
          await refreshStars();
          return { status: "ok" };
        } catch { return { status: "error", message: "Could not rename Constellation." }; }
      },
    });
  }, [roomId, live, messages, reconcile, refreshStars, refreshScreens, refreshFlows, refreshBuilds]);

  return null;
}
