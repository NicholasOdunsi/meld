"use server";

import {
  DesignFlowPlanResultSchema,
  StoredFlowPlanSchema,
  flowPlanProblems,
  toStoredFlowPlan,
} from "@meld/contracts";
import { z } from "zod";
import { resolveAgentReadiness } from "@/features/ai/agent-readiness";
import { composeInstruction } from "@/features/inspiration/picking/compose-instruction";
import { formatCraftRulesBlock } from "@/features/inspiration/picking/format-craft-rules-block";
import { formatTasteBlock } from "@/features/inspiration/picking/format-taste-block";
import { loadTasteBoard } from "@/features/inspiration/picking/load-taste-board";
import { createClient } from "@/lib/supabase/server";
import {
  adoptExistingScreens,
  buildFlowBatchInstruction,
  buildFlowPlanInstruction,
  handoffEdits,
  handoffInstruction,
  handoffProgressText,
  isBoardScreen,
  parseFlowPlanInstruction,
  partitionCanvasScreens,
  planInstructionScreens,
  releaseMiddleScreens,
  renameCollidingKeys,
  reusedScreenKeys,
  splitFlowBatches,
  stampFlowHandOff,
  type FlowDoc,
  type KeyedName,
} from "./design-flow-plan";

export type DesignFlowStart =
  | { status: "queued"; flowId: string; taskId: string }
  | { status: "error"; message: string };

export type DesignFlowStatus =
  | { status: "planning" }
  | { status: "building"; name: string; ready: number; total: number; detail?: string }
  | { status: "ready"; flowId: string; name: string; screenIds: string[]; total: number }
  | { status: "error"; message: string };

const START_FAILED = "Waly couldn’t start planning that flow. Try again.";
const OFFLINE = "Connect an agent on your Mac to have Waly design.";
const PLAN_FAILED = "I couldn't plan that flow. Try again.";
const REUSE_REJECTED = "An existing screen can only start or end a flow. Try again.";
const BUILD_FAILED = "The flow’s screens couldn’t be built. Check your connected agent and try again.";
const LOST = "Waly lost track of that flow. Try again.";
const SCREEN_INSTRUCTION_MAX_CHARS = 4_000;

const ID = z.string().uuid();
const StartInput = z.object({
  roomId: ID,
  instruction: z.string().trim().min(1).max(4_000),
  docTitle: z.string().trim().max(200).optional(),
  docText: z.string().max(12_000).optional(),
}).strict();
const StatusInput = z.object({ roomId: ID, flowId: ID }).strict();
const TaskState = z.enum(["pending", "completed", "failed"]);
const KeyedNames = z.array(z.object({ key: z.string(), name: z.string() }));
const StateSchema = z.object({
  flow: z.object({
    id: ID,
    roomId: ID,
    name: z.string(),
    status: z.enum(["planning", "building", "ready", "failed"]),
    plan: StoredFlowPlanSchema,
    buildTaskId: ID.nullable(),
    sideBuildTaskId: ID.nullable(),
  }),
  planTask: z.object({ state: TaskState, result: z.unknown(), instruction: z.string().nullable() }).nullable(),
  mainBuild: TaskState.nullable(),
  sideBuild: TaskState.nullable(),
  builtScreens: z.array(z.object({ id: ID, key: z.string() })),
  takenKeys: z.array(z.string()),
  existingScreens: KeyedNames,
  existingLayouts: KeyedNames,
  handoffs: z.array(z.object({ screenKey: z.string(), state: TaskState }).strict()).default([]),
});
const ClaimSchema = z.object({ taskId: ID, claimed: z.boolean() });

async function loadProjectName(supabase: Client, rooms: unknown): Promise<string> {
  try {
    const projectId = z.array(z.object({ project_id: z.string() })).catch([]).parse(rooms ?? [])[0]?.project_id;
    if (!projectId) return "";
    const projects = await supabase.from("projects").select("id,name").eq("id", projectId).limit(1);
    const name = z.array(z.object({ id: z.string(), name: z.string() })).catch([]).parse(projects.data ?? [])
      .find((row) => row.id === projectId)?.name.trim() ?? "";
    return name.slice(0, 120);
  } catch {
    return "";
  }
}

/** Screens the planner was told already exist, minus boards, so the build can link to them. */
function reusableScreens(instruction: string | null): KeyedName[] {
  return planInstructionScreens(instruction).filter((screen) => !isBoardScreen(screen));
}

function planForBuild(result: StoredPlan, taken: readonly string[], instruction: string | null): { plan: StoredPlan; reuse: Set<string> } | null {
  const existing = reusableScreens(instruction);
  // A middle step that names a screen another flow owns becomes its own screen
  // before a start or an end is allowed to adopt one.
  const released = releaseMiddleScreens(result, existing);
  const adopted = adoptExistingScreens(released, existing);
  const reuse = reusedScreenKeys(adopted, existing);
  const plan = stampFlowHandOff(renameCollidingKeys(adopted, new Set(taken), reuse), existing);
  const existingKeys = new Set(existing.map((screen) => screen.key));
  const blocked = flowPlanProblems(plan, existingKeys).some((problem) => problem.endsWith("reuses an existing screen"));
  return blocked ? null : { plan, reuse };
}

type Client = Awaited<ReturnType<typeof createClient>>;
type FlowState = z.infer<typeof StateSchema>;
type StoredPlan = FlowState["flow"]["plan"];

export async function generateDesignFlow(input: unknown): Promise<DesignFlowStart> {
  const parsed = StartInput.safeParse(input);
  if (!parsed.success) return { status: "error", message: START_FAILED };
  const { roomId, instruction, docTitle, docText } = parsed.data;
  try {
    const supabase = await createClient(new Headers());
    const readiness = await resolveAgentReadiness(supabase);
    if (!readiness.ready) return { status: "error", message: OFFLINE };
    const selected = readiness.providers.find((item) => item.provider === readiness.defaultProvider);
    if (!selected) return { status: "error", message: OFFLINE };
    // Best effort: the plan avoids keys and names the room already uses; the
    // server renames any key that still collides.
    // Docs live on the Mac, which sends docTitle/docText. The project name is the room's project.
    const [screens, flows, rooms] = await Promise.all([
      supabase.from("design_screens").select("screen_key,name").eq("room_id", roomId)
        .is("deleted_at", null).not("screen_key", "is", null)
        .order("created_at", { ascending: false }).limit(60),
      supabase.from("design_flows").select("name").eq("room_id", roomId).eq("kind", "design")
        .is("deleted_at", null).neq("status", "failed")
        .order("created_at", { ascending: false }).limit(20),
      supabase.from("rooms").select("project_id").eq("id", roomId).limit(1),
    ]);
    const rows: KeyedName[] = z.array(z.object({ screen_key: z.string(), name: z.string() }))
      .catch([]).parse(screens.data ?? []).map((row) => ({ key: row.screen_key, name: row.name }));
    const { screens: existingScreens, boards } = partitionCanvasScreens(rows);
    const existingFlows = z.array(z.object({ name: z.string() })).catch([]).parse(flows.data ?? []).map((row) => row.name);
    const projectName = await loadProjectName(supabase, rooms.data);
    const doc: FlowDoc | null = docText && docText.trim().length > 0
      ? { title: docTitle && docTitle.length > 0 ? docTitle : "Untitled", text: docText }
      : null;
    const { data, error } = await supabase.rpc("create_design_flow_plan", {
      target_room_id: roomId,
      target_device_id: selected.deviceId,
      target_provider: selected.provider,
      target_instruction: buildFlowPlanInstruction({
        request: instruction, projectName, doc, existingScreens, boards, existingFlows,
      }),
    });
    const created = z.object({ flowId: ID, taskId: ID }).safeParse(data);
    if (error || !created.success) return { status: "error", message: START_FAILED };
    return { status: "queued", ...created.data };
  } catch {
    return { status: "error", message: START_FAILED };
  }
}

export async function getDesignFlowStatus(input: unknown): Promise<DesignFlowStatus> {
  const parsed = StatusInput.safeParse(input);
  if (!parsed.success) return { status: "error", message: LOST };
  try {
    const supabase = await createClient(new Headers());
    const { data, error } = await supabase.rpc("read_design_flow_state", { target_flow_id: parsed.data.flowId });
    const state = StateSchema.safeParse(data);
    if (error || !state.success || state.data.flow.roomId !== parsed.data.roomId) {
      return { status: "error", message: LOST };
    }
    return await advance(supabase, state.data);
  } catch {
    return { status: "error", message: LOST };
  }
}

async function advance(supabase: Client, state: FlowState): Promise<DesignFlowStatus> {
  switch (state.flow.status) {
    case "planning":
      return startMainBatch(supabase, state);
    case "building":
      return continueBuild(supabase, state);
    case "ready":
      return readyStatus(state);
    case "failed":
      if (builtInPlanOrder(state).length > 0) return readyStatus(state);
      return { status: "error", message: state.flow.buildTaskId ? BUILD_FAILED : PLAN_FAILED };
  }
}

function builtInPlanOrder(state: FlowState): string[] {
  const idByKey = new Map(state.builtScreens.map((screen) => [screen.key, screen.id]));
  return state.flow.plan.screens.flatMap((screen) => {
    const screenId = idByKey.get(screen.key);
    return screenId ? [screenId] : [];
  });
}

function readyStatus(state: FlowState): DesignFlowStatus {
  return {
    status: "ready",
    flowId: state.flow.id,
    name: state.flow.name,
    screenIds: builtInPlanOrder(state),
    total: state.flow.plan.screens.length,
  };
}

async function finish(supabase: Client, flowId: string, status: "ready" | "failed"): Promise<void> {
  // Best effort: the next status read settles it again.
  await supabase
    .rpc("finish_design_flow", { target_flow_id: flowId, target_status: status })
    .then(undefined, () => undefined);
}

/** Built screens that are all there → ready; anything missing stays visible as "Not built". */
async function settle(supabase: Client, state: FlowState): Promise<DesignFlowStatus> {
  const built = builtInPlanOrder(state).length;
  const total = state.flow.plan.screens.length;
  await finish(supabase, state.flow.id, built === total ? "ready" : "failed");
  return built > 0 ? readyStatus(state) : { status: "error", message: BUILD_FAILED };
}

async function batchInstruction(
  supabase: Client,
  roomId: string,
  input: { plan: StoredPlan; batch: readonly string[]; instruction: string | null; existingScreens: KeyedName[]; existingLayouts: KeyedName[] },
): Promise<string> {
  const { request, doc } = parseFlowPlanInstruction(input.instruction);
  const board = await loadTasteBoard(supabase, roomId).catch(() => null);
  const tasteBlock = formatTasteBlock(board);
  const craftBlock = formatCraftRulesBlock(board);
  // The craft rules always ride along; the taste block only when it still fits
  // (composeInstruction drops it otherwise). The FLOW PLAN block is never cut.
  const base = buildFlowBatchInstruction({
    request,
    doc,
    plan: input.plan,
    batch: input.batch,
    existingScreens: input.existingScreens,
    existingLayouts: input.existingLayouts,
    maxChars: SCREEN_INSTRUCTION_MAX_CHARS - craftBlock.length - 2,
  });
  return composeInstruction({ base, tasteBlock, craftBlock, inspiration: [] });
}

async function editInstruction(supabase: Client, roomId: string, edit: Parameters<typeof handoffInstruction>[0]): Promise<string> {
  const board = await loadTasteBoard(supabase, roomId).catch(() => null);
  const base = handoffInstruction(edit);
  const craftBlock = formatCraftRulesBlock(board);
  return composeInstruction({
    base,
    tasteBlock: formatTasteBlock(board),
    craftBlock,
    inspiration: [],
    maxChars: SCREEN_INSTRUCTION_MAX_CHARS,
  });
}

function buildingDetail(state: FlowState, detail: string): DesignFlowStatus {
  return {
    status: "building",
    name: state.flow.name,
    ready: builtInPlanOrder(state).length,
    total: state.flow.plan.screens.length,
    detail,
  };
}

async function startMainBatch(supabase: Client, state: FlowState): Promise<DesignFlowStatus> {
  const task = state.planTask;
  if (!task || task.state === "pending") return { status: "planning" };
  const result = task.state === "completed" ? DesignFlowPlanResultSchema.safeParse(task.result) : null;
  if (!result?.success) {
    await finish(supabase, state.flow.id, "failed");
    return { status: "error", message: PLAN_FAILED };
  }
  const built = planForBuild(toStoredFlowPlan(result.data), state.takenKeys, task.instruction);
  if (!built) {
    await finish(supabase, state.flow.id, "failed");
    return { status: "error", message: REUSE_REJECTED };
  }
  const { plan, reuse } = built;
  const batch = splitFlowBatches(plan, reuse)[0] ?? [];
  const first = plan.screens.find((screen) => screen.key === batch[0]);
  if (!first) {
    await finish(supabase, state.flow.id, "failed");
    return { status: "error", message: PLAN_FAILED };
  }
  const instruction = await batchInstruction(supabase, state.flow.roomId, {
    plan, batch, instruction: task.instruction,
    existingScreens: state.existingScreens, existingLayouts: state.existingLayouts,
  });
  const { data, error } = await supabase.rpc("start_design_flow_build", {
    target_flow_id: state.flow.id,
    target_batch: "main",
    target_name: result.data.flowName,
    target_plan: plan,
    target_screen_name: first.name,
    target_instruction: instruction,
  });
  if (error || !ClaimSchema.safeParse(data).success) {
    await finish(supabase, state.flow.id, "failed");
    return { status: "error", message: BUILD_FAILED };
  }
  return { status: "building", name: result.data.flowName, ready: 0, total: plan.screens.length };
}

async function continueBuild(supabase: Client, state: FlowState): Promise<DesignFlowStatus> {
  const { flow } = state;
  const building: DesignFlowStatus = {
    status: "building", name: flow.name, ready: builtInPlanOrder(state).length, total: flow.plan.screens.length,
  };
  if (state.mainBuild === "failed" || state.sideBuild === "failed") return settle(supabase, state);
  if (state.mainBuild !== "completed") return building;
  const reuse = reusedScreenKeys(flow.plan, reusableScreens(state.planTask?.instruction ?? null));
  const side = splitFlowBatches(flow.plan, reuse)[1];
  if (side && !flow.sideBuildTaskId) {
    const first = flow.plan.screens.find((screen) => screen.key === side[0]);
    if (!first) return settle(supabase, state);
    const instruction = await batchInstruction(supabase, flow.roomId, {
      plan: flow.plan, batch: side, instruction: state.planTask?.instruction ?? null,
      existingScreens: state.existingScreens, existingLayouts: state.existingLayouts,
    });
    const { data, error } = await supabase.rpc("start_design_flow_build", {
      target_flow_id: flow.id,
      target_batch: "side",
      target_name: flow.name,
      target_plan: flow.plan,
      target_screen_name: first.name,
      target_instruction: instruction,
    });
    if (error || !ClaimSchema.safeParse(data).success) return settle(supabase, state);
    return building;
  }
  if (side && state.sideBuild !== "completed") return building;
  return continueHandoff(supabase, state);
}

/** After the new screens exist, edit a reused start so its new button is a real control. */
async function continueHandoff(supabase: Client, state: FlowState): Promise<DesignFlowStatus> {
  const reuse = reusedScreenKeys(state.flow.plan, reusableScreens(state.planTask?.instruction ?? null));
  const edits = handoffEdits(state.flow.plan, reuse);
  const known = new Map(state.handoffs.map((item) => [item.screenKey, item.state]));
  for (const edit of edits) {
    const editState = known.get(edit.screenKey);
    if (editState === "completed" || editState === "failed") continue;
    const detail = handoffProgressText(edit.screenName, edit.buttons.map((button) => button.label));
    if (editState === "pending") return buildingDetail(state, detail);
    const instruction = await editInstruction(supabase, state.flow.roomId, edit);
    const { data, error } = await supabase.rpc("start_design_flow_handoff", {
      target_flow_id: state.flow.id,
      target_screen_key: edit.screenKey,
      target_instruction: instruction,
    });
    if (error || !ClaimSchema.safeParse(data).success) return settle(supabase, state);
    return buildingDetail(state, detail);
  }
  return settle(supabase, state);
}
