import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ createClient: vi.fn(), readiness: vi.fn(), loadTasteBoard: vi.fn() }));
vi.mock("@/lib/supabase/server", () => ({ createClient: mocks.createClient }));
vi.mock("@/features/ai/agent-readiness", () => ({ resolveAgentReadiness: mocks.readiness }));
vi.mock("@/features/inspiration/picking/load-taste-board", () => ({ loadTasteBoard: mocks.loadTasteBoard }));

import { generateDesignFlow, getDesignFlowStatus } from "./design-flow-generation";

const roomId = "40000000-0000-4000-8000-000000000001";
const flowId = "50000000-0000-4000-8000-000000000001";
const taskId = "60000000-0000-4000-8000-000000000001";
const buildId = "60000000-0000-4000-8000-000000000002";
const sideId = "60000000-0000-4000-8000-000000000003";
const id = (n: number) => `70000000-0000-4000-8000-00000000000${n}`;

let rpcResults: Record<string, unknown>;
let tables: Record<string, unknown[]>;
const rpc = vi.fn(async (name: string, _args?: Record<string, unknown>) => ({ data: rpcResults[name] ?? null, error: null }));
function table(rows: unknown[]) {
  const builder: Record<string, unknown> = {};
  for (const method of ["select", "eq", "neq", "is", "not", "order", "limit"]) builder[method] = () => builder;
  builder.then = (resolve: (value: unknown) => unknown) => resolve({ data: rows, error: null });
  return builder;
}
const from = vi.fn((name: string) => table(tables[name] ?? []));
const calls = (name: string) => rpc.mock.calls.filter(([called]) => called === name).map(([, args]) => args ?? {});

beforeEach(() => {
  rpc.mockClear();
  from.mockClear();
  rpcResults = {};
  tables = {};
  mocks.createClient.mockResolvedValue({ rpc, from });
  mocks.readiness.mockResolvedValue({
    ready: true, defaultProvider: "codex", defaultDeviceId: "mac", providers: [{ provider: "codex", deviceId: "mac" }],
  });
  mocks.loadTasteBoard.mockResolvedValue(null);
});

const brief = JSON.stringify({
  request: "Design onboarding from my doc",
  doc: { title: "Plan", text: "1. Welcome 2. Verify" },
  existingScreens: [],
  existingFlows: [],
});

const planResult = {
  flowName: "Onboarding",
  screens: [
    { key: "welcome", name: "Welcome", role: "main", from: null, purpose: "Say hello." },
    { key: "verify", name: "Verify Phone", role: "main", from: null, purpose: "Enter the code." },
    { key: "forgot", name: "Forgot Password", role: "side", from: "welcome", purpose: "" },
  ],
  links: [
    { from: "welcome", to: "verify", label: "Get started" },
    { from: "welcome", to: "forgot", label: "Forgot password" },
  ],
};

const s = (key: string, role: "main" | "side" = "main", fromKey: string | null = null) =>
  ({ key, name: key.toUpperCase(), role, from: fromKey, purpose: null, samplePath: null });
const bigPlan = {
  screens: [...["a", "b", "c", "d", "e", "f"].map((key) => s(key)), s("g", "side", "a"), s("h", "side", "b")],
  links: [{ from: "a", to: "b", label: "Next" }],
};
const smallPlan = { screens: [s("a"), s("b"), s("c")], links: [] };

function state(overrides: Record<string, unknown> = {}, flow: Record<string, unknown> = {}) {
  return {
    flow: {
      id: flowId, roomId, name: "New flow", status: "planning", plan: { screens: [], links: [] },
      buildTaskId: null, sideBuildTaskId: null, ...flow,
    },
    planTask: null, mainBuild: null, sideBuild: null,
    builtScreens: [], takenKeys: [], existingScreens: [], existingLayouts: [],
    ...overrides,
  };
}

describe("generateDesignFlow", () => {
  it("queues a plan with the doc and what the room already has", async () => {
    tables.design_screens = [
      { screen_key: "home", name: "Your Picnic Plans" },
      { screen_key: "choose-vibe", name: "Choose Your Vibe" },
      { screen_key: "welcome", name: "Design System" },
      { screen_key: "board-mood", name: "Picnic colours" },
    ];
    tables.design_flows = [{ name: "Checkout" }];
    tables.rooms = [{ project_id: "80000000-0000-4000-8000-000000000001" }];
    tables.projects = [{ id: "80000000-0000-4000-8000-000000000001", name: "Pocket Picnic" }];
    rpcResults.create_design_flow_plan = { flowId, taskId };
    const result = await generateDesignFlow({
      roomId, instruction: "Design onboarding from my doc", docTitle: "Plan", docText: "1. Verify phone",
    });
    expect(result).toEqual({ status: "queued", flowId, taskId });
    const [args] = calls("create_design_flow_plan");
    expect(args).toMatchObject({ target_room_id: roomId, target_device_id: "mac", target_provider: "codex" });
    expect(JSON.parse(String(args?.target_instruction))).toEqual({
      request: "Design onboarding from my doc",
      projectName: "Pocket Picnic",
      doc: { title: "Plan", text: "1. Verify phone" },
      existingScreens: [
        { key: "home", name: "Your Picnic Plans" },
        { key: "choose-vibe", name: "Choose Your Vibe" },
      ],
      boards: [
        { key: "welcome", name: "Design System" },
        { key: "board-mood", name: "Picnic colours" },
      ],
      existingFlows: ["Checkout"],
    });
  });

  it("asks for an agent when none is ready", async () => {
    mocks.readiness.mockResolvedValue({ ready: false, reason: "offline" });
    expect(await generateDesignFlow({ roomId, instruction: "Design onboarding" }))
      .toEqual({ status: "error", message: "Connect an agent on your Mac to have Waly design." });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("rejects bad input without calling the database", async () => {
    expect((await generateDesignFlow({ roomId, instruction: " " })).status).toBe("error");
    expect((await generateDesignFlow({ roomId, instruction: "x", docText: "y".repeat(12_001) })).status).toBe("error");
    expect(rpc).not.toHaveBeenCalled();
  });
});

describe("getDesignFlowStatus", () => {
  it("waits while the plan is being written", async () => {
    rpcResults.read_design_flow_state = state({ planTask: { state: "pending", result: null, instruction: brief } });
    expect(await getDesignFlowStatus({ roomId, flowId })).toEqual({ status: "planning" });
    expect(rpc).toHaveBeenCalledWith("read_design_flow_state", { target_flow_id: flowId });
    expect(calls("start_design_flow_build")).toEqual([]);
  });

  it("claims the build once the plan is in, renaming a key the room already uses", async () => {
    rpcResults.read_design_flow_state = state({
      planTask: { state: "completed", result: planResult, instruction: brief },
      takenKeys: ["welcome"],
      existingLayouts: [{ key: "app", name: "App shell" }],
    });
    rpcResults.start_design_flow_build = { taskId: buildId, claimed: true };
    expect(await getDesignFlowStatus({ roomId, flowId }))
      .toEqual({ status: "building", name: "Onboarding", ready: 0, total: 3 });
    const [claim] = calls("start_design_flow_build");
    expect(claim).toMatchObject({ target_flow_id: flowId, target_batch: "main", target_name: "Onboarding", target_screen_name: "Welcome" });
    const plan = claim?.target_plan as typeof bigPlan;
    expect(plan.screens.map((item) => item.key)).toEqual(["welcome-2", "verify", "forgot"]);
    expect(plan.screens[2]?.from).toBe("welcome-2");
    expect(plan.links[0]?.from).toBe("welcome-2");
    const instruction = String(claim?.target_instruction);
    expect(instruction.startsWith("Design onboarding from my doc")).toBe(true);
    expect(instruction).toContain("FLOW PLAN");
    expect(instruction).toContain('- on welcome-2: "Get started" -> verify');
    expect(instruction.length).toBeLessThanOrEqual(4_000);
  });

  it("reuses an existing screen and drops a link back along the main path", async () => {
    const instruction = JSON.stringify({
      request: "Design onboarding",
      projectName: "Pocket Picnic",
      doc: { title: "Pocket Picnic App Plan", text: "Welcome, name, vibe, home." },
      existingScreens: [
        { key: "choose-vibe", name: "Choose Your Vibe" },
        { key: "home", name: "Your Picnic Plans" },
      ],
      boards: [{ key: "welcome", name: "Design System" }],
      existingFlows: [],
    });
    rpcResults.read_design_flow_state = state({
      planTask: {
        state: "completed",
        instruction,
        result: {
          flowName: "Onboarding",
          screens: [
            { key: "welcome", name: "Welcome", role: "main", from: null, purpose: "Hello." },
            { key: "name", name: "Your Name", role: "main", from: null, purpose: "Ask." },
            { key: "vibe", name: "Choose Your Vibe", role: "main", from: null, purpose: "Pick." },
            { key: "ready", name: "You're Ready", role: "main", from: null, purpose: "Done." },
            { key: "plans", name: "Your Picnic Plans", role: "main", from: null, purpose: "The plans." },
          ],
          links: [
            { from: "welcome", to: "name", label: "Continue" },
            { from: "name", to: "vibe", label: "Next" },
            { from: "vibe", to: "ready", label: "Next" },
            { from: "ready", to: "plans", label: "See your plans" },
            { from: "ready", to: "vibe", label: "Start Planning" },
          ],
        },
      },
      takenKeys: ["welcome", "choose-vibe", "home"],
    });
    rpcResults.start_design_flow_build = { taskId: buildId, claimed: true };
    expect(await getDesignFlowStatus({ roomId, flowId }))
      .toEqual({ status: "building", name: "Onboarding", ready: 0, total: 5 });
    const [claim] = calls("start_design_flow_build");
    const plan = claim?.target_plan as {
      screens: { key: string }[];
      links: { from: string; to: string; label: string }[];
      entryFrom: string | null;
      exitTo: string | null;
    };
    expect(plan.screens.map((item) => item.key)).toEqual(["welcome-2", "name", "vibe", "ready", "home"]);
    expect(plan.entryFrom).toBeNull();
    expect(plan.exitTo).toBe("home");
    expect(plan.links.map((link) => link.label)).toEqual(["Continue", "Next", "Next", "See your plans"]);
    expect(plan.links.at(-1)).toEqual({ from: "ready", to: "home", label: "See your plans" });
    const built = String(claim?.target_instruction);
    expect(built).toContain('- welcome-2 "Welcome" (main path)');
    expect(built).toContain('- name "Your Name" (main path)');
    expect(built).toContain('- vibe "Choose Your Vibe" (main path)');
    expect(built).toContain('- ready "You\'re Ready" (main path)');
    expect(built).toContain("Other screens in this flow");
    expect(built).toContain('- home "Your Picnic Plans"');
    expect(built).not.toContain("choose-vibe");
    expect(built).not.toContain("Start Planning");
  });

  it("builds a new vibe screen when planning reuses one in the middle, and starts from home", async () => {
    const instruction = JSON.stringify({
      request: "Plan a picnic",
      doc: null,
      existingScreens: [
        { key: "home", name: "Home" },
        { key: "choose-vibe", name: "Choose Your Vibe" },
      ],
    });
    rpcResults.read_design_flow_state = state({
      planTask: {
        state: "completed",
        instruction,
        result: {
          flowName: "Plan A Picnic",
          screens: [
            { key: "home", name: "Home", role: "main", from: null, purpose: "Plans." },
            { key: "name-picnic", name: "Name Your Picnic", role: "main", from: null, purpose: "Name it." },
            { key: "choose-vibe", name: "Choose Your Vibe", role: "main", from: null, purpose: "Pick." },
            { key: "basket", name: "Basket", role: "main", from: null, purpose: "Pack." },
          ],
          links: [
            { from: "home", to: "name-picnic", label: "Plan A Picnic" },
            { from: "name-picnic", to: "choose-vibe", label: "Next" },
            { from: "choose-vibe", to: "basket", label: "Choose This Vibe" },
          ],
        },
      },
      takenKeys: ["home", "choose-vibe"],
    });
    rpcResults.start_design_flow_build = { taskId: buildId, claimed: true };
    expect(await getDesignFlowStatus({ roomId, flowId }))
      .toEqual({ status: "building", name: "Plan A Picnic", ready: 0, total: 4 });
    const [claim] = calls("start_design_flow_build");
    const plan = claim?.target_plan as { screens: { key: string }[]; entryFrom: string | null; exitTo: string | null };
    expect(plan.screens.map((item) => item.key)).toEqual(["home", "name-picnic", "choose-vibe-2", "basket"]);
    expect(plan.entryFrom).toBe("home");
    expect(plan.exitTo).toBeNull();
    const built = String(claim?.target_instruction);
    expect(built).toContain('- choose-vibe-2 "Choose Your Vibe" (main path)');
    expect(built).toContain('- on choose-vibe-2: "Choose This Vibe" -> basket');
    expect(built).not.toContain("choose-vibe \"Choose Your Vibe\" (main path)");
  });

  it("adds the new button to Home after the new screens are built", async () => {
    const instruction = JSON.stringify({
      request: "Plan a picnic",
      doc: null,
      existingScreens: [{ key: "home", name: "Home" }],
    });
    const plan = {
      screens: [
        { key: "home", name: "Home", role: "main" as const, from: null, purpose: "Your plans.", samplePath: null },
        { key: "name-picnic", name: "Name Your Picnic", role: "main" as const, from: null, purpose: "Name it.", samplePath: null },
      ],
      links: [{ from: "home", to: "name-picnic", label: "Plan A Picnic" }],
      entryFrom: "home",
      exitTo: null,
    };
    const builtScreens = [
      { id: id(1), key: "home" },
      { id: id(2), key: "name-picnic" },
    ];
    const handoffId = "60000000-0000-4000-8000-000000000004";
    rpcResults.read_design_flow_state = state({
      planTask: { state: "completed", result: null, instruction },
      mainBuild: "completed",
      builtScreens,
    }, { status: "building", name: "Plan A Picnic", plan, buildTaskId: buildId });
    rpcResults.start_design_flow_handoff = { taskId: handoffId, claimed: true };
    expect(await getDesignFlowStatus({ roomId, flowId })).toEqual({
      status: "building", name: "Plan A Picnic", ready: 2, total: 2,
      detail: "Adding the Plan A Picnic button to Home…",
    });
    const [edit] = calls("start_design_flow_handoff");
    expect(edit).toMatchObject({ target_flow_id: flowId, target_screen_key: "home" });
    const text = String(edit?.target_instruction);
    expect(text).toContain('data-meld-action="name-picnic"');
    expect(text).toContain("Plan A Picnic");
    expect(text).toContain("Keep every other part of the screen the same");
    expect(calls("finish_design_flow")).toEqual([]);

    rpc.mockClear();
    rpcResults.read_design_flow_state = state({
      planTask: { state: "completed", result: null, instruction },
      mainBuild: "completed",
      handoffs: [{ screenKey: "home", state: "pending" }],
      builtScreens,
    }, {
      status: "building", name: "Plan A Picnic", buildTaskId: buildId,
      plan: { ...plan, handoffs: [{ screenKey: "home", taskId: handoffId }] },
    });
    expect(await getDesignFlowStatus({ roomId, flowId })).toEqual({
      status: "building", name: "Plan A Picnic", ready: 2, total: 2,
      detail: "Adding the Plan A Picnic button to Home…",
    });
    expect(calls("start_design_flow_handoff")).toEqual([]);

    rpc.mockClear();
    rpcResults.read_design_flow_state = state({
      planTask: { state: "completed", result: null, instruction },
      mainBuild: "completed",
      handoffs: [{ screenKey: "home", state: "completed" }],
      builtScreens,
    }, {
      status: "building", name: "Plan A Picnic", buildTaskId: buildId,
      plan: { ...plan, handoffs: [{ screenKey: "home", taskId: handoffId }] },
    });
    expect(await getDesignFlowStatus({ roomId, flowId })).toEqual({
      status: "ready", flowId, name: "Plan A Picnic", total: 2,
      screenIds: [id(1), id(2)],
    });
    expect(calls("finish_design_flow")).toEqual([{ target_flow_id: flowId, target_status: "ready" }]);
  });

  it.each([
    ["a plan that breaks the rules", { state: "completed", result: { ...planResult, screens: [planResult.screens[0], { ...planResult.screens[2], from: "nowhere" }] }, instruction: brief }],
    ["a plan task that failed", { state: "failed", result: null, instruction: brief }],
  ])("marks the flow failed for %s", async (_name, planTask) => {
    rpcResults.read_design_flow_state = state({ planTask });
    expect(await getDesignFlowStatus({ roomId, flowId }))
      .toEqual({ status: "error", message: "I couldn't plan that flow. Try again." });
    expect(calls("finish_design_flow")).toEqual([{ target_flow_id: flowId, target_status: "failed" }]);
    expect(calls("start_design_flow_build")).toEqual([]);
  });

  it("builds the side screens of a big flow after the main path", async () => {
    rpcResults.read_design_flow_state = state({
      planTask: { state: "completed", result: null, instruction: brief },
      mainBuild: "completed",
      builtScreens: ["a", "b", "c", "d", "e", "f"].map((key, index) => ({ id: id(index + 1), key })),
    }, { status: "building", name: "Onboarding", plan: bigPlan, buildTaskId: buildId });
    rpcResults.start_design_flow_build = { taskId: sideId, claimed: true };
    expect(await getDesignFlowStatus({ roomId, flowId }))
      .toEqual({ status: "building", name: "Onboarding", ready: 6, total: 8 });
    const [claim] = calls("start_design_flow_build");
    expect(claim).toMatchObject({ target_batch: "side", target_screen_name: "G" });
    expect(String(claim?.target_instruction)).toContain('- g "G" (side screen under a)');
    expect(String(claim?.target_instruction)).toContain("Other screens in this flow");
  });

  it("finishes when every batch is done, listing screens in plan order", async () => {
    rpcResults.read_design_flow_state = state({
      mainBuild: "completed", sideBuild: "completed",
      builtScreens: ["h", "g", "f", "e", "d", "c", "b", "a"].map((key, index) => ({ id: id(index + 1), key })),
    }, { status: "building", name: "Onboarding", plan: bigPlan, buildTaskId: buildId, sideBuildTaskId: sideId });
    expect(await getDesignFlowStatus({ roomId, flowId })).toEqual({
      status: "ready", flowId, name: "Onboarding", total: 8,
      screenIds: [id(8), id(7), id(6), id(5), id(4), id(3), id(2), id(1)],
    });
    expect(calls("finish_design_flow")).toEqual([{ target_flow_id: flowId, target_status: "ready" }]);
  });

  it("stores a flow with a missing screen as failed so the card shows it as Not built", async () => {
    rpcResults.read_design_flow_state = state({
      mainBuild: "completed",
      builtScreens: [{ id: id(1), key: "a" }, { id: id(2), key: "b" }],
    }, { status: "building", name: "Steps", plan: smallPlan, buildTaskId: buildId });
    expect(await getDesignFlowStatus({ roomId, flowId }))
      .toEqual({ status: "ready", flowId, name: "Steps", total: 3, screenIds: [id(1), id(2)] });
    expect(calls("finish_design_flow")).toEqual([{ target_flow_id: flowId, target_status: "failed" }]);
  });

  it("keeps what was built when a batch fails, and says so when nothing was", async () => {
    rpcResults.read_design_flow_state = state({
      mainBuild: "failed", builtScreens: [{ id: id(2), key: "b" }, { id: id(1), key: "a" }],
    }, { status: "building", name: "Onboarding", plan: bigPlan, buildTaskId: buildId });
    expect(await getDesignFlowStatus({ roomId, flowId }))
      .toEqual({ status: "ready", flowId, name: "Onboarding", total: 8, screenIds: [id(1), id(2)] });
    expect(calls("finish_design_flow")).toEqual([{ target_flow_id: flowId, target_status: "failed" }]);

    rpc.mockClear();
    rpcResults.read_design_flow_state = state({ mainBuild: "failed" },
      { status: "building", name: "Onboarding", plan: bigPlan, buildTaskId: buildId });
    expect(await getDesignFlowStatus({ roomId, flowId })).toEqual({
      status: "error", message: "The flow’s screens couldn’t be built. Check your connected agent and try again.",
    });
  });

  it("won't answer for a flow in another room", async () => {
    rpcResults.read_design_flow_state = state({}, { roomId: "40000000-0000-4000-8000-000000000002" });
    expect((await getDesignFlowStatus({ roomId, flowId })).status).toBe("error");
    expect(calls("start_design_flow_build")).toEqual([]);
  });
});
