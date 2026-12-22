import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  getAuthenticatedRepository: vi.fn(),
  createPrdRepository: vi.fn(),
  listRoomAiTaskStatuses: vi.fn(),
  roomHasPrd: vi.fn(),
  getRoomDesignHandoff: vi.fn(),
}));

vi.mock("server-only", () => ({}));
vi.mock("./session", () => ({
  getAuthenticatedRepository: mocks.getAuthenticatedRepository,
}));
vi.mock("@/features/prd/repository", () => ({
  createPrdRepository: mocks.createPrdRepository,
}));
vi.mock("@/features/design/design-handoff-reader", () => ({
  getRoomDesignHandoff: mocks.getRoomDesignHandoff,
}));
vi.mock("@/features/ai/room-task-status", async () => {
  const actual = await vi.importActual<
    typeof import("@/features/ai/room-task-status")
  >("@/features/ai/room-task-status");
  return {
    ...actual,
    listRoomAiTaskStatuses: mocks.listRoomAiTaskStatuses,
  };
});

import { createSupabaseRoomBackend } from "./supabase-backend";

const ROOM_ID = "40000000-0000-4000-8000-000000000004";
const WORKSPACE_ID = "30000000-0000-4000-8000-000000000003";
const AUTHOR_A = "10000000-0000-4000-8000-000000000001";
const AUTHOR_B = "10000000-0000-4000-8000-000000000002";

type StubResult = {
  data: unknown;
  error: unknown;
  count?: number | null;
};

function result(data: unknown, count?: number | null): StubResult {
  return { data, error: null, ...(count === undefined ? {} : { count }) };
}

function createSupabaseStub(input: {
  tableResults: Record<string, StubResult[]>;
  people: Array<{ user_id: string; email: string }>;
  members?: Array<{
    user_id: string;
    email: string;
    role?: "admin" | "member";
  }>;
}) {
  const calls: Array<{
    table: string;
    select?: { columns: string; options?: Record<string, unknown> };
    eq: Array<[string, unknown]>;
    is: Array<[string, unknown]>;
    order: Array<[string, Record<string, unknown> | undefined]>;
    limit?: number;
    range?: [number, number];
  }> = [];
  const rpc = vi.fn(
    async (name: string, args: Record<string, unknown>) => {
      if (name === "list_workspace_members") {
        return result(input.members ?? []);
      }
      if (name !== "list_room_people") {
        return { data: null, error: { message: `Unexpected RPC ${name}` } };
      }
      const requested = new Set(args.target_user_ids as string[]);
      return result(
        input.people.filter((person) => requested.has(person.user_id)),
      );
    },
  );
  const from = vi.fn((table: string) => {
    const next = input.tableResults[table]?.shift();
    if (!next) throw new Error(`Missing result for ${table}`);
    const call = { table, eq: [], is: [], order: [] } as (typeof calls)[number];
    calls.push(call);
    const builder: Record<string, unknown> = {};
    builder.select = vi.fn(
      (columns: string, options?: Record<string, unknown>) => {
        call.select = { columns, options };
        return builder;
      },
    );
    builder.eq = vi.fn((column: string, value: unknown) => {
      call.eq.push([column, value]);
      return builder;
    });
    builder.is = vi.fn((column: string, value: unknown) => {
      call.is.push([column, value]);
      return builder;
    });
    builder.not = vi.fn(() => builder);
    builder.in = vi.fn(() => builder);
    builder.order = vi.fn(
      (column: string, options?: Record<string, unknown>) => {
        call.order.push([column, options]);
        return builder;
      },
    );
    builder.limit = vi.fn((limit: number) => {
      call.limit = limit;
      return builder;
    });
    builder.range = vi.fn((fromIndex: number, toIndex: number) => {
      call.range = [fromIndex, toIndex];
      return builder;
    });
    builder.maybeSingle = vi.fn(async () => next);
    builder.then = (
      onFulfilled: (value: StubResult) => unknown,
      onRejected?: (reason: unknown) => unknown,
    ) => Promise.resolve(next).then(onFulfilled, onRejected);
    return builder;
  });
  const supabase = {
    from,
    rpc,
    storage: { from: vi.fn() },
  };
  return { supabase, calls, from, rpc };
}

function decisionRow(index: number, authorId = AUTHOR_A) {
  return {
    id: `40000000-0000-4000-8000-${String(index).padStart(12, "0")}`,
    source_message_id: null,
    summary: `Decision ${index}`,
    created_by: authorId,
    created_at: new Date(Date.UTC(2026, 0, 1, 0, index)).toISOString(),
  };
}

beforeEach(() => {
  vi.resetAllMocks();
  mocks.createPrdRepository.mockReturnValue({
    roomHasPrd: mocks.roomHasPrd,
  });
  mocks.getRoomDesignHandoff.mockResolvedValue(null);
});

describe("createSupabaseRoomBackend decision reads", () => {
  it("paginates beyond the PostgREST cap and scopes every page to the room", async () => {
    const rows = Array.from({ length: 1001 }, (_, index) =>
      decisionRow(index + 1, index % 2 === 0 ? AUTHOR_A : AUTHOR_B),
    );
    const fake = createSupabaseStub({
      tableResults: {
        rooms: [
          result({ workspace_id: WORKSPACE_ID }),
        ],
        decisions: [result(rows.slice(0, 1000)), result(rows.slice(1000))],
      },
      people: [
        { user_id: AUTHOR_A, email: "ada@example.com" },
        { user_id: AUTHOR_B, email: "maya@example.com" },
      ],
    });
    mocks.getAuthenticatedRepository.mockResolvedValue({
      supabase: fake.supabase,
      user: { id: AUTHOR_A },
      repository: {},
    });
    const backend = await createSupabaseRoomBackend();

    const decisions = await backend.listRoomDecisions(ROOM_ID);

    expect(decisions).toHaveLength(1001);
    expect(decisions[0]?.summary).toBe("Decision 1");
    expect(decisions.at(-1)?.summary).toBe("Decision 1001");
    const decisionCalls = fake.calls.filter(
      (call) => call.table === "decisions",
    );
    expect(decisionCalls.map((call) => call.range)).toEqual([
      [0, 999],
      [1000, 1999],
    ]);
    expect(
      decisionCalls.every((call) =>
        call.eq.some(
          ([column, value]) => column === "room_id" && value === ROOM_ID,
        ),
      ),
    ).toBe(true);
    expect(fake.rpc).toHaveBeenCalledWith("list_room_people", {
      target_room_id: ROOM_ID,
      target_user_ids: [AUTHOR_A, AUTHOR_B],
    });
  });
});

describe("createSupabaseRoomBackend overview reads", () => {
  function overviewBackend(prdCount: number) {
    const recentDecisions = [
      {
        ...decisionRow(3, AUTHOR_B),
        created_at: "2026-08-10T12:00:00.000Z",
      },
      {
        ...decisionRow(2, AUTHOR_A),
        created_at: "2026-08-09T12:00:00.000Z",
      },
      {
        ...decisionRow(1, AUTHOR_A),
        created_at: "2026-08-08T12:00:00.000Z",
      },
    ];
    const fake = createSupabaseStub({
      tableResults: {
        rooms: [
          result({
            workspace_id: WORKSPACE_ID,
            stage: "design",
            created_at: "2026-08-01T09:00:00.000Z",
            updated_at: "2026-08-03T09:00:00.000Z",
          }),
        ],
        room_participants: [
          result([
            { user_id: AUTHOR_B, access: "view", created_at: "2026-08-02" },
            { user_id: AUTHOR_A, access: "edit", created_at: "2026-08-01" },
          ]),
          result(null, 2),
        ],
        messages: [result([{ created_at: "2026-08-05T09:00:00.000Z" }])],
        room_stage_events: [
          result([{ created_at: "2026-08-06T09:00:00.000Z" }]),
        ],
        user_flows: [
          result(null, 1),
          result([{ created_at: "2026-08-07T09:00:00.000Z" }]),
        ],
        prds: [
          result(null, prdCount),
          result(
            prdCount > 0
              ? [
                  {
                    created_at: "2026-08-08T09:00:00.000Z",
                    updated_at: "2026-08-12T09:00:00.000Z",
                  },
                ]
              : [],
          ),
        ],
        decisions: [result(null, 1005), result(recentDecisions)],
      },
      people: [
        { user_id: AUTHOR_A, email: "ada@example.com" },
        { user_id: AUTHOR_B, email: "maya@example.com" },
      ],
    });
    mocks.getAuthenticatedRepository.mockResolvedValue({
      supabase: fake.supabase,
      user: { id: AUTHOR_A },
      repository: {},
    });
    return { fake, recentDecisions };
  }

  it("uses exact counts, logical PRD presence, and a separate newest-three query", async () => {
    const { fake } = overviewBackend(7);
    const backend = await createSupabaseRoomBackend();

    const overview = await backend.getRoomOverview(ROOM_ID);

    expect(overview).toMatchObject({
      stage: "design",
      latestActivityAt: "2026-08-12T09:00:00.000Z",
      participantCount: 2,
      participants: [
        { userId: AUTHOR_A, email: "ada@example.com", access: "edit" },
        { userId: AUTHOR_B, email: "maya@example.com", access: "view" },
      ],
      counts: { userFlows: 1, prds: 1, decisions: 1005 },
    });
    expect(overview.recentDecisions.map(({ summary }) => summary)).toEqual([
      "Decision 3",
      "Decision 2",
      "Decision 1",
    ]);
    const decisionCalls = fake.calls.filter(
      (call) => call.table === "decisions",
    );
    expect(decisionCalls).toHaveLength(2);
    expect(decisionCalls[0]?.select?.options).toMatchObject({
      count: "exact",
      head: true,
    });
    expect(decisionCalls[1]?.limit).toBe(3);
    expect(decisionCalls[1]?.order).toEqual([
      ["created_at", { ascending: false }],
      ["id", { ascending: false }],
    ]);
    expect(
      fake.calls
        .filter((call) => call.table !== "rooms")
        .every((call) =>
          call.eq.some(
            ([column, value]) => column === "room_id" && value === ROOM_ID,
          ),
        ),
    ).toBe(true);
    expect(mocks.listRoomAiTaskStatuses).not.toHaveBeenCalled();
    expect(mocks.roomHasPrd).not.toHaveBeenCalled();
  });

  it("reports zero PRDs when no version exists", async () => {
    overviewBackend(0);
    const backend = await createSupabaseRoomBackend();

    await expect(backend.getRoomOverview(ROOM_ID)).resolves.toMatchObject({
      counts: { prds: 0 },
    });
  });
});

// getRoomPageData produces the surfaceState every tab in the product depends
// on, and it was reachable only through the fake backend. Three mappings on the
// real path had nothing pinning them.
describe("createSupabaseRoomBackend page data", () => {
  function pageBackend(input: {
    stage?: "discovery" | "design" | "development";
    userFlowRow?: unknown;
    builtScreenCount?: number | null;
    decisionCount: number | null;
    humanMessageCount?: number | null;
    agentMessageCount?: number | null;
    attachmentCount?: number | null;
    inspirationCount?: number | null;
    prdStatusRow?: { status: string } | null;
    checklistRows?: Array<{ item_key: string; checked_at?: string }>;
    designReferenceCount?: number | null;
    designProfileRow?: { active_version_id: string | null } | null;
    latestScreenVersionRow?: { created_at: string } | null;
    latestDesignReferenceRow?: { created_at: string } | null;
    taskStatuses?: Array<{
      taskId: string;
      kind: string;
      status: string;
      initiatingUserId?: string;
    }>;
  }) {
    const listMessages = vi.fn(async () => []);
    const fake = createSupabaseStub({
      tableResults: {
        rooms: [
          result({
            id: ROOM_ID,
            workspace_id: WORKSPACE_ID,
            project_id: "70000000-0000-4000-8000-000000000007",
            name: "Customer interviews",
            owner_id: AUTHOR_A,
            stage: input.stage ?? "design",
            created_at: "2026-08-01T09:00:00.000Z",
            updated_at: "2026-08-03T09:00:00.000Z",
          }),
        ],
        user_flows: [result(input.userFlowRow ?? null)],
        design_screens: [result(null, input.builtScreenCount ?? 0)],
        decisions: [result(null, input.decisionCount)],
        // Two reads, in query order: human messages, then agent replies.
        messages: [
          result(null, input.humanMessageCount ?? 0),
          result(null, input.agentMessageCount ?? 0),
        ],
        attachments: [result(null, input.attachmentCount ?? 0)],
        prds: [result(input.prdStatusRow ?? null)],
        room_stage_checklist_items: [result(input.checklistRows ?? [])],
        room_participants: [
          result([
            { room_id: ROOM_ID, user_id: AUTHOR_A, access: "edit" },
          ]),
        ],
        design_references: [
          result(null, input.designReferenceCount ?? 0),
          result(input.latestDesignReferenceRow ?? null),
        ],
        design_system_profiles: [result(input.designProfileRow ?? null)],
        design_screen_versions: [result(input.latestScreenVersionRow ?? null)],
        room_inspiration: [result(null, input.inspirationCount ?? 0)],
      },
      people: [],
      members: [
        { user_id: AUTHOR_A, email: "ada@example.com", role: "admin" },
      ],
    });
    mocks.getAuthenticatedRepository.mockResolvedValue({
      supabase: fake.supabase,
      user: { id: AUTHOR_A, email: "ada@example.com", user_metadata: {} },
      repository: { listMessages },
    });
    mocks.roomHasPrd.mockResolvedValue(false);
    mocks.listRoomAiTaskStatuses.mockResolvedValue(input.taskStatuses ?? []);
    return { fake, listMessages };
  }

  it("maps user flow presence, decision count, and active PRD tasks", async () => {
    const { fake, listMessages } = pageBackend({
      userFlowRow: { room_id: ROOM_ID },
      builtScreenCount: 2,
      decisionCount: 4,
      humanMessageCount: 5,
      agentMessageCount: 3,
      attachmentCount: 6,
      prdStatusRow: { status: "accepted" },
      checklistRows: [
        { item_key: "design_reviewed", checked_at: "2026-08-05T10:00:00.000Z" },
      ],
      designReferenceCount: 3,
      designProfileRow: {
        active_version_id: "90000000-0000-4000-8000-000000000009",
      },
      latestScreenVersionRow: { created_at: "2026-08-09T10:00:00.000Z" },
      latestDesignReferenceRow: { created_at: "2026-08-04T10:00:00.000Z" },
      taskStatuses: [
        // Only a live prd_generate opens the PRD surface; a settled one does
        // not, and no other kind ever does.
        { taskId: "task-running", kind: "prd_generate", status: "running" },
        { taskId: "task-done", kind: "prd_generate", status: "completed" },
        { taskId: "task-gone", kind: "prd_generate", status: "cancelled" },
        {
          taskId: "task-flow",
          kind: "user_flow_generate",
          status: "running",
          initiatingUserId: AUTHOR_A,
        },
        {
          taskId: "task-flow-done",
          kind: "user_flow_generate",
          status: "completed",
          initiatingUserId: AUTHOR_A,
        },
      ],
    });
    const backend = await createSupabaseRoomBackend();

    const page = await backend.getRoomPageData({
      roomId: ROOM_ID,
      workspaceId: WORKSPACE_ID,
      requestedSurface: "decisions",
    });

    expect(page?.surfaceState).toEqual({
      hasUserFlow: true,
      hasPrd: false,
      hasPrdTask: true,
      hasBuiltDesignScreen: true,
      decisionCount: 4,
      stage: "design",
      hasInspiration: false,
    });
    const designScreenCall = fake.calls.find(
      (call) => call.table === "design_screens",
    );
    expect(designScreenCall).toMatchObject({
      select: { columns: "id", options: { count: "exact", head: true } },
      eq: [
        ["room_id", ROOM_ID],
        ["state", "built"],
      ],
      is: [["deleted_at", null]],
    });
    const designReferenceCalls = fake.calls.filter(
      (call) => call.table === "design_references",
    );
    expect(designReferenceCalls[0]).toMatchObject({
      select: { columns: "id", options: { count: "exact", head: true } },
      eq: [["room_id", ROOM_ID]],
    });
    expect(designReferenceCalls[1]).toMatchObject({
      select: { columns: "created_at" },
      eq: [["room_id", ROOM_ID]],
      order: [["created_at", { ascending: false }]],
      limit: 1,
    });
    const designProfileCall = fake.calls.find(
      (call) => call.table === "design_system_profiles",
    );
    expect(designProfileCall).toMatchObject({
      select: { columns: "active_version_id" },
      eq: [["workspace_id", WORKSPACE_ID]],
    });
    const screenVersionCall = fake.calls.find(
      (call) => call.table === "design_screen_versions",
    );
    expect(screenVersionCall).toMatchObject({
      select: { columns: "created_at" },
      eq: [["room_id", ROOM_ID]],
      order: [["created_at", { ascending: false }]],
      limit: 1,
    });
    expect(page?.activePrdTaskIds).toEqual(["task-running"]);
    expect(page?.activeUserFlowTaskIds).toEqual(["task-flow"]);
    expect(page?.hasUserFlow).toBe(true);
    // Stage-readiness signals are folded in from the same page read so the
    // coaching panel never queries on its own.
    expect(page?.stageReadiness).toEqual({
      participantCount: 1,
      hasHumanMessage: true,
      hasAgentReply: true,
      hasPrd: false,
      prdStatus: "accepted",
      userFlowCount: 1,
      decisionCount: 4,
      designAssetCount: 6,
      manualChecks: { problem_framed: false, design_reviewed: true },
      builtScreenCount: 2,
      designReferenceCount: 3,
      hasDesignProfile: true,
      // The later of the two revision sources wins.
      designReviewedAt: "2026-08-05T10:00:00.000Z",
      latestDesignRevisionAt: "2026-08-09T10:00:00.000Z",
    });
    // The resolved surface is not the conversation, so the message read is
    // skipped rather than paid for a panel that will not render it.
    expect(listMessages).not.toHaveBeenCalled();
    expect(page?.messages).toEqual([]);
  });

  // A null count from the `head: true` query silently means "no decisions",
  // which removes the Decisions tab and rewrites the reader's URL to
  // `?tab=conversation` if that was the tab they asked for.
  it("treats an absent decision count as no decisions", async () => {
    const { listMessages } = pageBackend({ decisionCount: null });
    const backend = await createSupabaseRoomBackend();

    const page = await backend.getRoomPageData({
      roomId: ROOM_ID,
      workspaceId: WORKSPACE_ID,
      requestedSurface: "decisions",
    });

    expect(page?.surfaceState).toEqual({
      hasUserFlow: false,
      hasPrd: false,
      hasPrdTask: false,
      hasBuiltDesignScreen: false,
      decisionCount: 0,
      stage: "design",
      hasInspiration: false,
    });
    // Nothing else exists, so the Room falls back to its conversation and the
    // messages are read after all.
    expect(listMessages).toHaveBeenCalledExactlyOnceWith(ROOM_ID);
  });

  // The handoff panel only ever renders once a Room reaches Development
  // (stage-coaching-panel gates it on checklist.isTerminal), so a non-
  // development Room must not pay for the snapshot query at all.
  it("skips the design handoff read for a Room outside development", async () => {
    pageBackend({ stage: "design", decisionCount: 0 });
    const backend = await createSupabaseRoomBackend();

    const page = await backend.getRoomPageData({
      roomId: ROOM_ID,
      workspaceId: WORKSPACE_ID,
      requestedSurface: "conversation",
    });

    expect(mocks.getRoomDesignHandoff).not.toHaveBeenCalled();
    expect(page?.designHandoff).toBeNull();
  });

  it("fetches and returns the design handoff for a Room in development", async () => {
    const handoff = {
      id: "80000000-0000-4000-8000-000000000008",
      manifest: { screens: [] },
      startScreenId: null,
      profileVersionId: null,
      prdRevision: null,
      createdAt: "2026-08-14T10:00:00.000Z",
    };
    mocks.getRoomDesignHandoff.mockResolvedValue(handoff);
    pageBackend({ stage: "development", decisionCount: 0 });
    const backend = await createSupabaseRoomBackend();

    const page = await backend.getRoomPageData({
      roomId: ROOM_ID,
      workspaceId: WORKSPACE_ID,
      requestedSurface: "conversation",
    });

    expect(mocks.getRoomDesignHandoff).toHaveBeenCalledExactlyOnceWith(
      ROOM_ID,
    );
    expect(page?.designHandoff).toEqual(handoff);
  });
});

describe("createSupabaseRoomBackend deleteRoom", () => {
  async function backendWithStorage(remove: () => Promise<unknown>) {
    const fake = createSupabaseStub({ tableResults: {}, people: [] });
    fake.supabase.storage.from = vi.fn(() => ({ remove })) as never;
    const repository = {
      listAttachmentStoragePaths: vi.fn(async () => [`${ROOM_ID}/brief.pdf`]),
      deleteRoom: vi.fn(async () => undefined),
    };
    mocks.getAuthenticatedRepository.mockResolvedValue({
      supabase: fake.supabase,
      user: { id: AUTHOR_A },
      repository,
    });
    return { backend: await createSupabaseRoomBackend(), repository };
  }

  it("still deletes the room when removing its files fails, and logs the leftovers", async () => {
    const log = vi.spyOn(console, "error").mockImplementation(() => {});
    const { backend, repository } = await backendWithStorage(async () => ({
      data: null,
      error: { message: "storage down" },
    }));
    await expect(backend.deleteRoom({ workspaceId: WORKSPACE_ID, roomId: ROOM_ID })).resolves.toBeUndefined();
    expect(repository.deleteRoom).toHaveBeenCalledWith(ROOM_ID);
    expect(log).toHaveBeenCalledWith(
      "deleteRoom attachment cleanup failed",
      expect.objectContaining({ roomId: ROOM_ID, storagePaths: [`${ROOM_ID}/brief.pdf`] }),
    );
  });

  it("logs a cleanup that throws", async () => {
    const log = vi.spyOn(console, "error").mockImplementation(() => {});
    const { backend } = await backendWithStorage(async () => {
      throw new Error("network");
    });
    await backend.deleteRoom({ workspaceId: WORKSPACE_ID, roomId: ROOM_ID });
    expect(log).toHaveBeenCalledWith("deleteRoom attachment cleanup failed", expect.anything());
  });

  it("stays quiet when the files are removed", async () => {
    const log = vi.spyOn(console, "error").mockImplementation(() => {});
    const { backend } = await backendWithStorage(async () => ({ data: [], error: null }));
    await backend.deleteRoom({ workspaceId: WORKSPACE_ID, roomId: ROOM_ID });
    expect(log).not.toHaveBeenCalled();
  });
});
