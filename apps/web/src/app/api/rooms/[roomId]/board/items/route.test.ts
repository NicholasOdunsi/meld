import { beforeEach, describe, expect, it, vi } from "vitest";
import { PUT } from "./route";

const { getClaims, rpc, fake } = vi.hoisted(() => ({ getClaims: vi.fn(), rpc: vi.fn(), fake: vi.fn() }));
vi.mock("@/features/rooms/e2e-gate", () => ({ isRoomFakeEnabled: fake }));
vi.mock("@/lib/supabase/server", () => ({ createClient: () => ({ auth: { getClaims }, rpc }) }));

async function put(roomId: string, body: unknown, status = 200) {
  const response = await PUT(
    new Request(`https://orion.test/api/rooms/${roomId}/board/items`, { method: "PUT", body: JSON.stringify(body) }),
    { params: Promise.resolve({ roomId }) },
  );
  expect(response.status).toBe(status);
  expect(response.headers.get("Cache-Control")).toBe("private, no-store");
  return response.json();
}

describe("room board items route", () => {
  beforeEach(() => {
    fake.mockReturnValue(false);
    rpc.mockReset().mockResolvedValue({ data: null, error: null });
    getClaims.mockResolvedValue({ data: { claims: { sub: crypto.randomUUID() } }, error: null });
  });

  it("removes the screens and flows whose frames left the board", async () => {
    const room = crypto.randomUUID(), screen = crypto.randomUUID(), flow = crypto.randomUUID();
    expect(await put(room, { screenIds: [screen], flowIds: [flow], deleted: true })).toEqual({ status: "ok" });
    expect(rpc).toHaveBeenCalledWith("set_canvas_items_deleted", {
      target_room_id: room, target_screen_ids: [screen], target_flow_ids: [flow], make_deleted: true,
    });
  });

  it("restores them on undo", async () => {
    const room = crypto.randomUUID(), screen = crypto.randomUUID();
    await put(room, { screenIds: [screen], flowIds: [], deleted: false });
    expect(rpc).toHaveBeenCalledWith("set_canvas_items_deleted", expect.objectContaining({ make_deleted: false }));
  });

  it("reports a refused change as an error so the Mac retries", async () => {
    rpc.mockResolvedValue({ data: null, error: { code: "P0001" } });
    expect(await put(crypto.randomUUID(), { screenIds: [crypto.randomUUID()], flowIds: [], deleted: true }, 500))
      .toEqual({ status: "error" });
  });

  it("skips the database for an empty change", async () => {
    expect(await put(crypto.randomUUID(), { screenIds: [], flowIds: [], deleted: true })).toEqual({ status: "ok" });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("rejects bad input and missing sessions", async () => {
    expect(await put("bad", { screenIds: [], flowIds: [], deleted: true }, 400)).toEqual({ status: "error" });
    expect(await put(crypto.randomUUID(), { screenIds: ["ds-x"], flowIds: [], deleted: true }, 400)).toEqual({ status: "error" });
    expect(await put(crypto.randomUUID(), { screenIds: [], flowIds: [], deleted: true, roomId: "x" }, 400)).toEqual({ status: "error" });
    getClaims.mockResolvedValue({ data: null, error: null });
    expect(await put(crypto.randomUUID(), { screenIds: [], flowIds: [], deleted: true }, 401)).toEqual({ status: "error" });
    expect(rpc).not.toHaveBeenCalled();
  });
});
