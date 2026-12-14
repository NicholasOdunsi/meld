import { beforeEach, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  createClient: vi.fn(),
  resolveAgentReadiness: vi.fn(),
  cancelAITask: vi.fn(),
}));
vi.mock("@/lib/supabase/server", () => ({ createClient: mocks.createClient }));
vi.mock("@/features/ai/agent-readiness", () => ({ resolveAgentReadiness: mocks.resolveAgentReadiness }));
vi.mock("@/features/ai/task-service", () => ({ cancelAITask: mocks.cancelAITask }));

import { routeWalyStep } from "./waly-step";
import { walyStepInstruction } from "./waly-step-instruction";

const input = {
  roomId: "40000000-0000-4000-8000-000000000001",
  request: "show our colours and fonts on the canvas",
  snapshot: "Project: Pocket Picnic",
  history: [],
};
const taskId = "50000000-0000-4000-8000-000000000001";
const plan = {
  say: "I'll put your colours and fonts on the canvas.",
  steps: [{ tool: "make_board", brief: "Show the colours and fonts.", title: "Colours and fonts" }],
  done: true,
};
const rpc = vi.fn();

beforeEach(() => {
  vi.clearAllMocks();
  rpc.mockReset();
  mocks.createClient.mockResolvedValue({ rpc });
  mocks.cancelAITask.mockResolvedValue(undefined);
  mocks.resolveAgentReadiness.mockResolvedValue({
    ready: true,
    defaultProvider: "codex",
    providers: [{ provider: "codex", deviceId: "local-device" }],
  });
});

it("queues waly_step and returns the validated plan", async () => {
  rpc.mockResolvedValueOnce({ data: { id: taskId } }).mockResolvedValueOnce({ data: plan });
  expect(await routeWalyStep(input)).toEqual(plan);
  expect(rpc).toHaveBeenCalledWith("create_ai_task", expect.objectContaining({ target_kind: "waly_step" }));
  expect(rpc).toHaveBeenCalledWith("read_waly_step_result", { target_task_id: taskId });
});

it("returns null for a plan the contract rejects and does not cancel a settled task", async () => {
  rpc.mockResolvedValueOnce({ data: { id: taskId } }).mockResolvedValueOnce({
    data: { say: "x".repeat(201), steps: [], done: true },
  });
  expect(await routeWalyStep(input)).toBeNull();
  expect(mocks.cancelAITask).not.toHaveBeenCalled();
});

it("returns null without a task when the request is empty", async () => {
  expect(await routeWalyStep({ ...input, request: "  " })).toBeNull();
  expect(rpc).not.toHaveBeenCalled();
});

it("puts the completeness question in the instruction and leaves it out otherwise", () => {
  const question = "Has every part of the request been done? If not, return only the missing steps; if yes, return no steps and done=true.";
  const withCheck = walyStepInstruction({ ...input, check: question });
  expect(withCheck).toContain(question);
  expect(JSON.parse(withCheck ?? "{}").check).toBe(question);
  const plain = walyStepInstruction(input);
  expect(plain).not.toContain("Has every part");
  expect(JSON.parse(plain ?? "{}").check).toBeUndefined();
});

it("shrinks the snapshot and history until the instruction fits", () => {
  const instruction = walyStepInstruction({
    ...input,
    snapshot: "s".repeat(16_000),
    history: [{ tool: "read_doc", ok: true, detail: "d".repeat(12_000) }],
  });
  expect(instruction).not.toBeNull();
  expect(instruction?.length).toBeLessThanOrEqual(20_000);
  expect(instruction).toContain(input.request);
});

it("cancels a task that does not finish", async () => {
  vi.useFakeTimers();
  try {
    rpc.mockImplementation((name: string) => Promise.resolve(
      name === "create_ai_task" ? { data: { id: taskId } } : { data: null },
    ));
    const choice = routeWalyStep(input);
    await vi.advanceTimersByTimeAsync(30_000);
    expect(await choice).toBeNull();
    expect(mocks.cancelAITask).toHaveBeenCalledWith({ rpc }, taskId);
  } finally {
    vi.useRealTimers();
  }
});
