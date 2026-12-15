import { beforeEach, describe, expect, it, vi } from "vitest";
import { encodeBoard, MAX_SAVED_BYTES } from "@/features/canvas-excalidraw/board-persistence";
import { GET, PUT } from "./route";

const { getClaims, fake } = vi.hoisted(() => ({ getClaims: vi.fn(), fake: vi.fn() }));
vi.mock("@/features/rooms/e2e-gate", () => ({ isRoomFakeEnabled: fake }));
vi.mock("@/lib/supabase/server", () => ({
  createClient: () => ({
    auth: { getClaims },
    from: () => ({ select: () => ({ eq: () => ({ maybeSingle: () => ({ data: null, error: null }) }) }) }),
  }),
}));

const elements = [{ id: "box", type: "rectangle", x: 24, y: 12, width: 160, height: 90 }];
const screens = [{ id: "welcome", rev: 2, html: "<h1>Welcome</h1>", snapshot: true as const }];
const body = { expectedRevision: 0, document: encodeBoard(elements, screens) };

async function request(roomId: string, save?: unknown, status = 200) {
  const context = { params: Promise.resolve({ roomId }) };
  const url = `https://orion.test/api/rooms/${roomId}/board`;
  const response = save === undefined
    ? await GET(new Request(url), context)
    : await PUT(new Request(url, { method: "PUT", body: JSON.stringify(save) }), context);
  expect(response.status).toBe(status);
  expect(response.headers.get("Cache-Control")).toBe("private, no-store");
  return response.json();
}

describe("room board route", () => {
  beforeEach(() => {
    fake.mockReturnValue(true);
    getClaims.mockResolvedValue({ data: { claims: { sub: crypto.randomUUID() } }, error: null });
  });

  it("round trips a board and keeps the newer revision after a stale save", async () => {
    const id = crypto.randomUUID();
    expect(await request(id)).toEqual({ status: "ok", revision: 0, elements: [], screens: [] });
    expect(await request(id, body)).toEqual({ status: "saved", revision: 1 });
    expect(await request(id, { ...body, document: encodeBoard([], []) })).toEqual({ status: "conflict", revision: 1 });
    expect(await request(id)).toEqual({ status: "ok", revision: 1, elements, screens });
  });

  it("does not treat an inaccessible room as an empty board", async () => {
    fake.mockReturnValue(false);
    expect(await request(crypto.randomUUID())).toEqual({ status: "error" });
  });

  it("rejects invalid room ids and attempts to override the room", async () => {
    expect(await request("bad", undefined, 400)).toEqual({ status: "error" });
    expect(await request("bad", body, 400)).toEqual({ status: "error" });
    expect(await request(crypto.randomUUID(), { ...body, roomId: crypto.randomUUID() }, 400)).toEqual({ status: "error" });
  });

  it("requires a session for both methods", async () => {
    getClaims.mockResolvedValue({ data: null, error: null });
    const id = crypto.randomUUID();
    expect(await request(id, undefined, 401)).toEqual({ status: "error" });
    expect(await request(id, body, 401)).toEqual({ status: "error" });
  });

  it("rejects an oversized but otherwise valid document, bad schema and negative revisions", async () => {
    const id = crypto.randomUUID();
    for (const document of [body.document.padEnd(MAX_SAVED_BYTES + 1), '{"version":2,"elements":[],"screens":[]}']) {
      expect(await request(id, { ...body, document }, 400)).toEqual({ status: "error" });
    }
    expect(await request(id, { ...body, expectedRevision: -1 }, 400)).toEqual({ status: "error" });
    expect(await request(id, body)).toEqual({ status: "saved", revision: 1 });
  });
});
