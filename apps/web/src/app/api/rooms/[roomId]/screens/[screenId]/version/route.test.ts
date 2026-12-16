import { beforeEach, describe, expect, it, vi } from "vitest";
import { MAX_SCREEN_SOURCE_BYTES } from "@meld/screen-runtime/source";
import { HEAD, PUT } from "./route";

const { getClaims, rpc, eq, maybeSingle } = vi.hoisted(() => ({
  getClaims: vi.fn(), rpc: vi.fn(), eq: vi.fn().mockReturnThis(), maybeSingle: vi.fn(),
}));
vi.mock("@/lib/supabase/server", () => ({
  createClient: () => ({
    auth: { getClaims }, rpc,
    from: () => ({ select: () => ({ eq, is: () => ({ maybeSingle }) }) }),
  }),
}));

const roomId = crypto.randomUUID();
const screenId = crypto.randomUUID();
const versionId = crypto.randomUUID();
const body = {
  baseVersionId: crypto.randomUUID(), kind: "html", entry: "index.html",
  files: { "index.html": '<button data-goto="next">Continue</button>' }, links: ["next"],
};

async function save(input: unknown, status = 200, params = { roomId, screenId }) {
  const request = new Request("https://orion.test", {
    method: "PUT", body: typeof input === "string" ? input : JSON.stringify(input),
  });
  const response = await PUT(request, { params: Promise.resolve(params) });
  expect(response.status).toBe(status);
  expect(response.headers.get("Cache-Control")).toBe("private, no-store");
  return response.json();
}

describe("Mac screen version route", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    getClaims.mockResolvedValue({ data: { claims: { sub: crypto.randomUUID() } }, error: null });
    maybeSingle.mockResolvedValue({ data: { id: screenId }, error: null });
  });

  it("reports support independently of room access", () => {
    const response = HEAD();
    expect(response.status).toBe(204);
    expect(response.headers.get("X-Orion-Screen-Version")).toBe("1");
    expect(response.body).toBeNull();
    expect(getClaims).not.toHaveBeenCalled();
  });

  it.each(["saved", "conflict"])("returns %s without retrying the edit", async status => {
    rpc.mockResolvedValue({ data: { status, versionId }, error: null });
    expect(await save(body)).toEqual({ status, versionId });
    expect(eq).toHaveBeenCalledWith("room_id", roomId);
    expect(eq).toHaveBeenCalledWith("id", screenId);
    expect(rpc).toHaveBeenCalledExactlyOnceWith("save_canvas_screen_version", {
      target_screen_id: screenId, base_version: body.baseVersionId, new_files: body.files,
      new_links: body.links, new_kind: body.kind, new_entry: body.entry,
    });
  });

  it("refuses signed-out, inaccessible and cross-room writes", async () => {
    getClaims.mockResolvedValueOnce({ data: null, error: null });
    expect(await save(body, 401)).toEqual({ status: "error" });
    maybeSingle.mockResolvedValueOnce({ data: null, error: null });
    expect(await save(body, 404)).toEqual({ status: "error" });
    maybeSingle.mockResolvedValueOnce({ data: null, error: { message: "unavailable" } });
    expect(await save(body, 500)).toEqual({ status: "error" });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("rejects invalid paths, extra IDs, malformed and oversized edits before writing", async () => {
    await save(body, 400, { roomId: "bad", screenId });
    await save(body, 400, { roomId, screenId: "bad" });
    for (const value of [
      "{", { ...body, screenId }, { ...body, roomId }, { ...body, baseVersionId: "bad" },
      { ...body, entry: "missing" }, { ...body, links: ["../"] },
      { ...body, files: { "index.html": "a".repeat(MAX_SCREEN_SOURCE_BYTES + 1) } },
    ]) expect(await save(value, 400)).toEqual({ status: "error" });
    expect(maybeSingle).not.toHaveBeenCalled();
    expect(rpc).not.toHaveBeenCalled();
  });

  it("never reports a rejected write as saved", async () => {
    rpc.mockResolvedValue({ error: { message: "not_authorized" }, data: null });
    expect(await save(body, 500)).toEqual({ status: "error" });
  });
});
