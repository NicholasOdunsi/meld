// @vitest-environment jsdom
import { act, render } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { AgentReadiness } from "@/features/ai/agent-readiness";
import type { RoomMessage } from "@/features/rooms/repository";

const mocks = vi.hoisted(() => ({
  postMessage: vi.fn(),
  stageRoomAttachment: vi.fn(),
  discardStagedRoomAttachment: vi.fn(),
  listRoomTaskStatuses: vi.fn(),
  listRoomStarMetadata: vi.fn(),
  linkRoomStarFollowup: vi.fn(),
  renameRoomStar: vi.fn(),
  setRoomStarConstellation: vi.fn(),
  renameRoomConstellation: vi.fn(),
  generateDesignScreen: vi.fn(),
  getDesignScreenGeneration: vi.fn(),
  generateDesignFlow: vi.fn(),
  getDesignFlowStatus: vi.fn(),
  listRoomFlowFeed: vi.fn(),
  dismissMessageProposal: vi.fn(),
  listRoomScreenFeed: vi.fn(),
  loadRoomScreen: vi.fn(),
  saveSiteFlows: vi.fn(),
  onMessage: undefined as ((message: unknown) => void) | undefined,
  unsubscribe: vi.fn(),
}));
vi.mock("@/features/design/design-screen-generation", () => ({
  generateDesignScreen: mocks.generateDesignScreen,
  getDesignScreenGeneration: mocks.getDesignScreenGeneration,
}));
vi.mock("@/features/rooms/proposals", () => ({ dismissMessageProposal: mocks.dismissMessageProposal }));
vi.mock("./screen-feed", () => ({ listRoomScreenFeed: mocks.listRoomScreenFeed }));
vi.mock("@/features/design/design-flow-generation", () => ({
  generateDesignFlow: mocks.generateDesignFlow,
  getDesignFlowStatus: mocks.getDesignFlowStatus,
}));
vi.mock("./flow-feed", () => ({ listRoomFlowFeed: mocks.listRoomFlowFeed }));
vi.mock("@/features/canvas-excalidraw/load-screen", () => ({ loadRoomScreen: mocks.loadRoomScreen }));
vi.mock("@/features/canvas/screen-preview-doc", () => ({ buildFramePreviewDoc: () => "<html>doc</html>" }));
vi.mock("@/features/design/site-flows", () => ({ saveSiteFlows: mocks.saveSiteFlows }));

vi.mock("@/features/rooms/actions", () => ({
  postMessage: mocks.postMessage,
  stageRoomAttachment: mocks.stageRoomAttachment,
  discardStagedRoomAttachment: mocks.discardStagedRoomAttachment,
  listRoomTaskStatuses: mocks.listRoomTaskStatuses,
}));
vi.mock("@/features/rooms/star-actions", () => ({
  listRoomStarMetadata: mocks.listRoomStarMetadata,
  linkRoomStarFollowup: mocks.linkRoomStarFollowup,
  renameRoomStar: mocks.renameRoomStar,
  setRoomStarConstellation: mocks.setRoomStarConstellation,
  renameRoomConstellation: mocks.renameRoomConstellation,
}));
vi.mock("@/features/rooms/room-message-subscription", () => ({
  subscribeToProductionRoom: (_roomId: string, onMessage: (message: unknown) => void) => {
    mocks.onMessage = onMessage;
    return mocks.unsubscribe;
  },
  subscribeToDevelopmentRoom: (_roomId: string, onMessage: (message: unknown) => void) => {
    mocks.onMessage = onMessage;
    return mocks.unsubscribe;
  },
}));

import type { StreamHandlers } from "./bridge";
import { NativeStreamBridge } from "./native-stream-bridge";

type TestWindow = Window & { webkit?: unknown; __orionStream?: StreamHandlers };

function message(overrides: Partial<RoomMessage>): RoomMessage {
  return {
    id: "m1",
    roomId: "r1",
    clientId: "c1",
    authorType: "human",
    authorId: "u1",
    initiatedBy: null,
    aiTaskId: null,
    provider: null,
    body: "hello",
    citedMessageIds: [],
    citedEvidenceIds: [],
    assumptions: [],
    suggestedNextQuestions: [],
    proposedAction: null,
    kind: "conversation",
    prdContext: null,
    prdChange: null,
    attachments: [],
    createdAt: "2026-11-14T10:00:00.000Z",
    delivery: "persisted",
    ...overrides,
  };
}

const readiness: AgentReadiness = {
  ready: true,
  defaultProvider: "claude",
  defaultDeviceId: "d1",
  providers: [{ provider: "claude", deviceId: "d1", deviceName: "Mac", models: ["sonnet"], defaultModel: "sonnet" }],
};

const props = {
  roomId: "r1",
  projectId: "p1",
  currentUser: { id: "u1", name: "Odunsi" },
  participants: [{ userId: "u1", email: "odunsi@example.com" }],
  initialMessages: [message({})],
  realtimeMode: "production" as const,
  readiness,
};

describe("NativeStreamBridge", () => {
  let nativePost: ReturnType<typeof vi.fn>;
  beforeEach(() => {
    nativePost = vi.fn();
    mocks.listRoomTaskStatuses.mockResolvedValue([]);
    mocks.listRoomStarMetadata.mockResolvedValue({ stars: [], constellations: [] });
    mocks.listRoomScreenFeed.mockResolvedValue([]);
    mocks.listRoomFlowFeed.mockResolvedValue([]);
    mocks.generateDesignScreen.mockResolvedValue({ status: "queued", taskId: "d1", screenId: "s1" });
    mocks.dismissMessageProposal.mockResolvedValue({});
    (window as TestWindow).webkit = { messageHandlers: { orion: { postMessage: nativePost } } };
  });
  afterEach(() => {
    delete (window as TestWindow).webkit;
    vi.clearAllMocks();
  });

  const streamPosts = () =>
    nativePost.mock.calls.map((call) => call[0]).filter((m) => m.type === "stream");

  it("posts the stream snapshot on mount", async () => {
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    const last = streamPosts().at(-1);
    expect(last).toMatchObject({
      v: 1,
      type: "stream",
      roomId: "r1",
      projectId: "p1",
      currentUserName: "Odunsi",
      send: { canSend: true },
    });
    expect(last.messages).toHaveLength(1);
    expect(last.messages[0]).toMatchObject({ id: "m1", authorName: "Odunsi", text: "hello" });
  });

  it("posts again when a realtime message arrives", async () => {
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    await act(async () => {
      mocks.onMessage?.(
        message({
          id: "m2",
          clientId: "c2",
          authorType: "product_agent",
          authorId: null,
          aiTaskId: "t1",
          body: "On it.",
          createdAt: "2026-11-14T10:01:00.000Z",
        }),
      );
    });
    const last = streamPosts().at(-1);
    expect(last.messages.map((row: { id: string }) => row.id)).toEqual(["m1", "m2"]);
    expect(last.messages[1]).toMatchObject({ authorKind: "orion", authorName: "Orion" });
  });

  it("registers post, which sends a Product Agent message and reports ok", async () => {
    mocks.postMessage.mockResolvedValue({
      message: message({ id: "m3", clientId: "c3", body: "Hi Orion", createdAt: "2026-11-14T10:02:00.000Z" }),
      agentTask: { status: "queued", taskId: "t9" },
    });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    let result: unknown;
    await act(async () => {
      result = await (window as TestWindow).__orionStream!.post({
        roomId: "r1",
        body: "Hi Orion",
        providerOverride: "claude",
        modelOverride: "sonnet",
      });
    });
    expect(result).toEqual({ status: "ok" });
    expect(mocks.postMessage).toHaveBeenCalledWith(
      expect.objectContaining({
        roomId: "r1",
        body: "Hi Orion",
        mentionedUserIds: [],
        mentionsProductAgent: true,
        agentKind: "product",
        providerOverride: "claude",
        modelOverride: "sonnet",
        clientId: expect.stringMatching(/^[0-9a-f-]{36}$/),
      }),
    );
    // The new message shows without waiting for realtime.
    expect(streamPosts().at(-1).messages.map((row: { id: string }) => row.id)).toContain("m3");
  });

  it("sends a reply inside a Star as a follow-up of that Star", async () => {
    mocks.postMessage.mockResolvedValue({
      message: message({ id: "m6", body: "A follow-up" }),
      agentTask: { status: "queued", taskId: "t10" },
    });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    await act(async () => {
      await (window as TestWindow).__orionStream!.post({
        roomId: "r1", body: "A follow-up", starTaskId: "t1", starTitle: "Checkout",
      });
    });
    expect(mocks.postMessage).toHaveBeenCalledWith(
      expect.objectContaining({ roomId: "r1", starFollowupOfTaskId: "t1" }),
    );
    expect(mocks.linkRoomStarFollowup).not.toHaveBeenCalled();
  });

  it("never shows a Star follow-up in the main chat, even before the Star list refreshes", async () => {
    mocks.listRoomTaskStatuses.mockResolvedValue([{
      taskId: "t1", sourceMessageId: "m1", initiatingUserId: "u1", provider: "claude", kind: "room_reply",
      agentKind: "product", status: "completed", createdAt: "2026-11-14T10:00:01.000Z", updatedAt: "2026-11-14T10:00:02.000Z",
    }]);
    // The server's Star list is stale: it does not know about the follow-up yet.
    mocks.listRoomStarMetadata.mockResolvedValue({
      stars: [{ taskId: "t1", title: "Checkout", constellation: null, followupMessageIds: [] }],
      constellations: [],
    });
    mocks.postMessage.mockResolvedValue({
      message: message({ id: "m6", clientId: "c6", body: "A follow-up", createdAt: "2026-11-14T10:05:00.000Z" }),
      agentTask: { status: "queued", taskId: "t10" },
    });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    await act(async () => {
      await (window as TestWindow).__orionStream!.post({
        roomId: "r1", body: "A follow-up", starTaskId: "t1", starTitle: "Checkout",
      });
    });
    const first = streamPosts().find((snapshot) => snapshot.messages.some((row: { id: string }) => row.id === "m6"));
    const star = first.stars.find((row: { id: string }) => row.id === "t1");
    expect(star.followupMessageIds).toContain("m6");
  });

  it("keeps a Star follow-up out of the main chat when realtime delivers it before the send finishes", async () => {
    mocks.listRoomTaskStatuses.mockResolvedValue([{
      taskId: "t1", sourceMessageId: "m1", initiatingUserId: "u1", provider: "claude", kind: "room_reply",
      agentKind: "product", status: "completed", createdAt: "2026-11-14T10:00:01.000Z", updatedAt: "2026-11-14T10:00:02.000Z",
    }]);
    mocks.postMessage.mockImplementation(async (input: { clientId: string }) => {
      const sent = message({ id: "m7", clientId: input.clientId, body: "Quick one", createdAt: "2026-11-14T10:06:00.000Z" });
      mocks.onMessage?.(sent); // realtime wins the race
      await Promise.resolve();
      return { message: sent, agentTask: { status: "queued", taskId: "t11" } };
    });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    await act(async () => {
      await (window as TestWindow).__orionStream!.post({ roomId: "r1", body: "Quick one", starTaskId: "t1", starTitle: "Checkout" });
    });
    const first = streamPosts().find((snapshot) => snapshot.messages.some((row: { id: string }) => row.id === "m7"));
    const star = first.stars.find((row: { id: string }) => row.id === "t1");
    expect(star?.followupMessageIds ?? []).toContain("m7");
  });

  it("keeps a message sent from a Star inside that Star while the server catches up", async () => {
    mocks.listRoomTaskStatuses.mockResolvedValue([
      { taskId: "t1", sourceMessageId: "m1", initiatingUserId: "u1", provider: "claude", kind: "room_reply",
        agentKind: "product", status: "completed", createdAt: "2026-11-14T10:00:01.000Z", updatedAt: "2026-11-14T10:00:02.000Z" },
    ]);
    let finishPost: (value: unknown) => void = () => {};
    mocks.postMessage.mockImplementation((input: { clientId: string }) => {
      // Realtime delivers the new message before the server has linked it to the Star.
      mocks.onMessage?.(message({ id: "m7", clientId: input.clientId, body: "In the Star", createdAt: "2026-11-14T10:05:00.000Z" }));
      return new Promise((resolve) => { finishPost = resolve; });
    });
    // The server's follow-up list is still empty when the first refresh lands.
    mocks.listRoomStarMetadata.mockResolvedValue({
      stars: [{ taskId: "t1", title: "Checkout", constellation: null, followupMessageIds: [] }],
      constellations: [],
    });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    let sending: Promise<unknown> = Promise.resolve();
    await act(async () => {
      sending = (window as TestWindow).__orionStream!.post({ roomId: "r1", body: "In the Star", starTaskId: "t1", starTitle: "Checkout" });
    });
    const during = streamPosts().at(-1);
    expect(during.messages.map((row: { id: string }) => row.id)).toContain("m7");
    expect(during.stars.find((star: { id: string }) => star.id === "t1").followupMessageIds).toContain("m7");
    await act(async () => {
      finishPost({ message: message({ id: "m7", clientId: "ignored", body: "In the Star" }), agentTask: { status: "queued", taskId: "t11" } });
      await sending;
    });
    expect(streamPosts().at(-1).stars.map((star: { id: string }) => star.id)).toEqual(["t1"]);
  });

  it("reports an error when Orion could not be asked to reply, but keeps the message", async () => {
    mocks.postMessage.mockResolvedValue({
      message: message({ id: "m4", clientId: "c4", body: "Hi", createdAt: "2026-11-14T10:03:00.000Z" }),
      agentTask: { status: "retryable_error", message: "We could not ask the agent to reply. Please try again." },
    });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    let result: unknown;
    await act(async () => {
      result = await (window as TestWindow).__orionStream!.post({ roomId: "r1", body: "Hi" });
    });
    expect(result).toEqual({ status: "error", message: "We could not ask the agent to reply. Please try again." });
    expect(streamPosts().at(-1).messages.map((row: { id: string }) => row.id)).toContain("m4");
  });

  it("stages a native file and passes its ID when sending", async () => {
    mocks.stageRoomAttachment.mockResolvedValue({ id: "a0000000-0000-4000-8000-000000000001" });
    mocks.postMessage.mockResolvedValue({
      message: message({ id: "m5", body: "with file" }),
      agentTask: { status: "queued", taskId: "t9" },
    });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    const bridge = (window as TestWindow).__orionStream!;
    let staged: unknown;
    await act(async () => {
      staged = await bridge.stage({ roomId: "r1", name: "notes.txt", mimeType: "text/plain", base64: btoa("hello") });
    });
    expect(staged).toEqual({ status: "ok", path: "/staged/a0000000-0000-4000-8000-000000000001" });
    expect(mocks.stageRoomAttachment).toHaveBeenCalledWith(expect.any(FormData));
    await act(async () => {
      await bridge.post({ roomId: "r1", body: "with file", attachmentIds: ["a0000000-0000-4000-8000-000000000001"] });
    });
    expect(mocks.postMessage).toHaveBeenCalledWith(expect.objectContaining({
      attachmentIds: ["a0000000-0000-4000-8000-000000000001"],
    }));
  });

  it("reports a plain error when sending throws", async () => {
    mocks.postMessage.mockRejectedValue(new Error("boom"));
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    let result: unknown;
    await act(async () => {
      result = await (window as TestWindow).__orionStream!.post({ roomId: "r1", body: "Hi" });
    });
    expect(result).toEqual({ status: "error", message: "Orion couldn't send that right now. Try again." });
  });

  it("ignores a post for a different room and an empty body", async () => {
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    const post = (window as TestWindow).__orionStream!.post;
    await act(async () => {
      expect(await post({ roomId: "other", body: "x" })).toMatchObject({ status: "error" });
      expect(await post({ roomId: "r1", body: "   " })).toMatchObject({ status: "error" });
    });
    expect(mocks.postMessage).not.toHaveBeenCalled();
  });

  it("saves a site map for the current room only", async () => {
    mocks.saveSiteFlows.mockResolvedValue({ status: "saved" });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    const bridge = (window as TestWindow).__orionStream!;
    const flows = [{ name: "Shopping", plan: { screens: [], links: [] } }];
    expect(await bridge.saveSiteFlows!({ roomId: "other", starId: "s1", flows })).toEqual({ status: "error" });
    expect(mocks.saveSiteFlows).not.toHaveBeenCalled();
    expect(await bridge.saveSiteFlows!({ roomId: "r1", starId: "s1", flows })).toEqual({ status: "saved" });
    expect(mocks.saveSiteFlows).toHaveBeenCalledExactlyOnceWith({ roomId: "r1", starId: "s1", flows });
  });

  it("unsubscribes and unregisters on unmount", async () => {
    const { unmount } = render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    unmount();
    expect(mocks.unsubscribe).toHaveBeenCalled();
    expect((window as TestWindow).__orionStream).toBeUndefined();
  });

  it("starts a new Product Agent design proposal only once", async () => {
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    const reply = message({ id: "m9", clientId: "c9", authorType: "product_agent", authorId: null,
      aiTaskId: "t1", body: "On it.", createdAt: new Date().toISOString(),
      proposedAction: { kind: "design_screen", instruction: "A fintech balance screen", name: "Balance", screenId: null } });
    await act(async () => { mocks.onMessage?.(reply); });
    await act(async () => { mocks.onMessage?.(reply); });
    expect(mocks.generateDesignScreen).toHaveBeenCalledTimes(1);
    expect(mocks.generateDesignScreen).toHaveBeenCalledWith({ roomId: "r1", proposalMessageId: "m9", instruction: "A fintech balance screen" });
    expect(mocks.dismissMessageProposal).toHaveBeenCalledWith("m9");
  });

  it("recovers a proposal received while the page was closed", async () => {
    const old = message({ id: "m8", authorType: "product_agent", authorId: null, aiTaskId: "t1",
      proposedAction: { kind: "design_screen", instruction: "Old", name: null, screenId: null } });
    render(<NativeStreamBridge {...props} initialMessages={[old]} />);
    await act(async () => {});
    expect(mocks.generateDesignScreen).toHaveBeenCalledWith({ roomId: "r1", proposalMessageId: "m8", instruction: "Old" });
  });

  it("offers retry only for a design proposal in the current room", async () => {
    const proposal = message({ id: "m8", proposedAction: { kind: "design_screen", instruction: "Balance", name: null, screenId: null } });
    render(<NativeStreamBridge {...props} initialMessages={[proposal]} />);
    await act(async () => {});
    const bridge = (window as TestWindow).__orionStream!;
    expect(await bridge.retryDesignProposal({ roomId: "another", messageId: "m8" })).toEqual({ status: "error", message: expect.any(String) });
    expect(await bridge.retryDesignProposal({ roomId: "r1", messageId: "unknown" })).toEqual({ status: "error", message: expect.any(String) });
    expect(await bridge.retryDesignProposal({ roomId: "r1", messageId: "m8" })).toEqual({ status: "ok" });
  });

  it("builds directly for @Design Agent", async () => {
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    let result: unknown;
    await act(async () => { result = await (window as TestWindow).__orionStream!.post({ roomId: "r1", body: "@Design Agent a login screen" }); });
    expect(result).toEqual({ status: "ok" });
    expect(mocks.generateDesignScreen).toHaveBeenCalledWith({ roomId: "r1", instruction: "a login screen" });
    expect(mocks.postMessage).not.toHaveBeenCalled();
  });

  it("reports a completed design task that produced no screen as an error, not pending", async () => {
    mocks.listRoomTaskStatuses.mockResolvedValue([
      { taskId: "d1", kind: "design_screen_generate", status: "completed", updatedAt: "2026-11-15T10:00:00.000Z" },
    ]);
    mocks.getDesignScreenGeneration.mockResolvedValue({ taskId: "d1", screenId: "s1", versionId: null, promoted: null });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    await act(async () => {});
    let result: unknown;
    await act(async () => { result = await (window as TestWindow).__orionStream!.designStatus!({ roomId: "r1", taskId: "d1" }); });
    expect(result).toMatchObject({ status: "error" });
  });

  it("sends a built screen document once per version", async () => {
    mocks.listRoomScreenFeed.mockResolvedValue([{ id: "s1", name: "Balance", state: "built", updating: false,
      currentVersionId: "v1", formFactor: "mobile", createdAt: "2026-11-15T10:00:00.000Z" }]);
    mocks.loadRoomScreen.mockResolvedValue({ id: "s1", name: "Balance", state: "built" });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    await act(async () => {});
    const docs = nativePost.mock.calls.map((call) => call[0]).filter((entry) => entry.type === "screen");
    expect(docs).toHaveLength(1);
    expect(docs[0]).toMatchObject({ v: 1, roomId: "r1", screenId: "s1", versionId: "v1", html: "<html>doc</html>" });
  });

  it("sends stored flows and plans flows through designFlow and designFlowStatus", async () => {
    const plan = { screens: [{ key: "welcome", name: "Welcome", role: "main", from: null, purpose: "Say hi", samplePath: null }], links: [] };
    const flow = { id: "f1", name: "Onboarding", kind: "design", status: "building", starId: null, plan };
    mocks.listRoomFlowFeed.mockResolvedValue([flow]);
    mocks.generateDesignFlow.mockResolvedValue({ status: "queued", flowId: "f1", taskId: "t1" });
    mocks.getDesignFlowStatus.mockResolvedValue({ status: "building", name: "Onboarding", ready: 0, total: 1 });
    render(<NativeStreamBridge {...props} />);
    await act(async () => {});
    await act(async () => {});
    expect(streamPosts().at(-1).flows).toEqual([flow]);

    const bridge = (window as TestWindow).__orionStream!;
    let result: unknown;
    await act(async () => { result = await bridge.designFlow!({ roomId: "other", instruction: "Design onboarding" }); });
    expect(result).toMatchObject({ status: "error" });
    expect(mocks.generateDesignFlow).not.toHaveBeenCalled();

    const input = { roomId: "r1", instruction: "Design onboarding", docTitle: "Plan", docText: "Steps" };
    await act(async () => { result = await bridge.designFlow!(input); });
    expect(result).toEqual({ status: "queued", flowId: "f1", taskId: "t1" });
    expect(mocks.generateDesignFlow).toHaveBeenCalledWith(input);

    await act(async () => { result = await bridge.designFlowStatus!({ roomId: "r1", flowId: "f1" }); });
    expect(result).toEqual({ status: "building", name: "Onboarding", ready: 0, total: 1 });
    expect(mocks.getDesignFlowStatus).toHaveBeenCalledWith({ roomId: "r1", flowId: "f1" });
  });
});
