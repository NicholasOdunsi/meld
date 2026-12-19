import { beforeEach, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  createClient: vi.fn(),
  resolveAgentReadiness: vi.fn(),
  cancelAITask: vi.fn(),
}));
vi.mock("@/lib/supabase/server", () => ({ createClient: mocks.createClient }));
vi.mock("@/features/ai/agent-readiness", () => ({ resolveAgentReadiness: mocks.resolveAgentReadiness }));
vi.mock("@/features/ai/task-service", () => ({ cancelAITask: mocks.cancelAITask }));

import { routeWalyAction } from "./waly-action";

const input = {
  roomId: "40000000-0000-4000-8000-000000000001",
  transcript: "Can I see the running site alongside my designs?",
  context: "Workspace: Open panes: Browser, Canvas.",
};
const taskId = "50000000-0000-4000-8000-000000000001";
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

it.each([
  [{ action: "site_to_canvas", confidence: 0.9 }, "site_to_canvas"],
  [{ action: "site_to_canvas", confidence: 0.5 }, "ask"],
  [{ action: "site_to_canvas", confidence: 5 }, "fallback"],
  [{ action: "answer", confidence: 0.9 }, "fallback"],
  [{ action: "run_a_command", confidence: 0.9 }, "fallback"],
  [{ action: "edit_element", confidence: 0.9 }, "fallback"],
  [{ action: "edit_element", confidence: 0.9, edit: { kind: "color" } }, "fallback"],
  [{ action: "edit_element", confidence: 0.9, edit: { kind: "move" } }, "fallback"],
  [{ action: "create_screen", confidence: 0.9, edit: { kind: "remove" } }, "fallback"],
  [{ action: "board", confidence: 0.94, title: "Design system" }, "fallback"],
  [{ action: "create_screen", confidence: 0.9, brief: "A mood board" }, "fallback"],
])("validates %j before choosing %s", async (result, expected) => {
  rpc.mockResolvedValueOnce({ data: { id: taskId } }).mockResolvedValueOnce({ data: result });
  expect(await routeWalyAction(input)).toBe(expected);
  expect(rpc).toHaveBeenCalledWith("create_ai_task", expect.objectContaining({ target_kind: "waly_action" }));
});

it.each([
  { action: "create_screen", title: "Settings", confidence: 0.92, requestType: "create_screen" },
  { action: "edit_screen", confidence: 0.52 },
  { action: "write_doc", confidence: 0.9 },
  { action: "edit_doc", confidence: 0.54 },
  { action: "draw", title: "Sign-up flow", confidence: 0.9 },
  { action: "board", title: "Design system", brief: "Show the colours and fonts.", confidence: 0.94 },
  { action: "board", title: "Mood", brief: "A calm picnic mood board.", confidence: 0.52 },
  { action: "edit_element", confidence: 0.91, edit: { kind: "color", value: "#ef4444" } },
  { action: "edit_element", confidence: 0.52, edit: { kind: "remove" } },
])("returns structured choices and confidence", async (result) => {
  rpc.mockResolvedValueOnce({ data: { id: taskId } }).mockResolvedValueOnce({ data: result });
  expect(await routeWalyAction(input)).toEqual(result);
});

it("keeps edit on an edit_element result", async () => {
  const result = {
    action: "edit_element",
    confidence: 0.88,
    edit: { kind: "move", position: "after", value: null, snippet: null },
  };
  rpc.mockResolvedValueOnce({ data: { id: taskId } }).mockResolvedValueOnce({ data: result });
  expect(await routeWalyAction(input)).toEqual(result);
});

// A coding bot on the owner's Mac (Codex, Claude) takes 10–20 s to start and answer,
// so the routing wait must outlast that or Waly can never act.
it("waits long enough for a coding bot that answers after 15 seconds", async () => {
  vi.useFakeTimers();
  try {
    const result = { action: "write_doc", confidence: 0.9, title: "Onboarding plan" };
    let answered = false;
    setTimeout(() => { answered = true; }, 15_000);
    rpc.mockImplementation((name: string) => Promise.resolve(
      name === "create_ai_task" ? { data: { id: taskId } } : { data: answered ? result : null },
    ));
    const choice = routeWalyAction(input);
    await vi.advanceTimersByTimeAsync(16_000);
    expect(await choice).toEqual(result);
    expect(mocks.cancelAITask).not.toHaveBeenCalled();
  } finally {
    vi.useRealTimers();
  }
});

it("returns at the deadline and cancels a task queued late", async () => {
  vi.useFakeTimers();
  try {
    rpc.mockImplementation(() => new Promise((resolve) => {
      setTimeout(() => resolve({ data: { id: taskId } }), 30_100);
    }));
    const choice = routeWalyAction(input);
    await vi.advanceTimersByTimeAsync(30_000);
    expect(await choice).toBe("fallback");
    await vi.advanceTimersByTimeAsync(100);
    expect(mocks.cancelAITask).toHaveBeenCalledWith({ rpc }, taskId);
    expect(rpc).toHaveBeenCalledTimes(1);
  } finally {
    vi.useRealTimers();
  }
});
