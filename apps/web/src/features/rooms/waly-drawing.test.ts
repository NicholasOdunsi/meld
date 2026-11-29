import { beforeEach, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ createClient: vi.fn(), readiness: vi.fn() }));
vi.mock("@/lib/supabase/server", () => ({ createClient: mocks.createClient }));
vi.mock("@/features/ai/agent-readiness", () => ({ resolveAgentReadiness: mocks.readiness }));

import { readWalyDrawing, startWalyDrawing } from "./waly-drawing";

const roomId = "40000000-0000-4000-8000-000000000001";
const taskId = "50000000-0000-4000-8000-000000000001";
const rpc = vi.fn();

beforeEach(() => {
  rpc.mockReset();
  mocks.createClient.mockResolvedValue({ rpc });
  mocks.readiness.mockResolvedValue({
    ready: true, defaultProvider: "codex", providers: [{ provider: "codex", deviceId: "mac" }],
  });
});

it("requires room edit access before starting a connected agent task", async () => {
  rpc.mockResolvedValueOnce({ data: false });
  expect(await startWalyDrawing({ roomId, instruction: "Draw a sign-up flow" })).toMatchObject({ status: "error" });
  expect(rpc).toHaveBeenCalledExactlyOnceWith("can_edit_room", { target_room: roomId });
});

it("queues a drawing in the current room", async () => {
  rpc.mockResolvedValueOnce({ data: true }).mockResolvedValueOnce({ data: { id: taskId } });
  expect(await startWalyDrawing({ roomId, instruction: "Draw a sign-up flow" })).toEqual({ status: "queued", taskId });
  expect(rpc).toHaveBeenCalledWith("create_ai_task", expect.objectContaining({
    target_kind: "waly_drawing", target_room_id: roomId, target_instruction: "Draw a sign-up flow",
  }));
});

it("returns a drawing only after validating its room-scoped result", async () => {
  rpc.mockResolvedValueOnce({ data: { status: "pending" } });
  expect(await readWalyDrawing(roomId, taskId)).toEqual({ status: "pending" });
  expect(rpc).toHaveBeenCalledWith("read_waly_drawing_result", { target_room_id: roomId, target_task_id: taskId });
  rpc.mockResolvedValueOnce({ data: { status: "ready", drawing: { title: "Empty", nodes: [], edges: [] } } });
  expect(await readWalyDrawing(roomId, taskId)).toMatchObject({ status: "error" });
});
