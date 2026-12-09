import { describe, expect, it, vi } from "vitest";
import { createBoardHandlers } from "./native-board-handlers";

const ROOM = "6f9619ff-8b86-4011-b42d-00c04fc964ff";
const OTHER = "7f9619ff-8b86-4011-b42d-00c04fc964ff";

function deps() {
  return {
    read: vi.fn(async () => ({ status: "ok" as const, revision: 3, elements: [{ id: "a", type: "rectangle" }], screens: [] })),
    save: vi.fn(async () => ({ status: "saved" as const, revision: 4 })),
  };
}

describe("createBoardHandlers", () => {
  it("reads this room's board as JSON", async () => {
    const d = deps();
    const handlers = createBoardHandlers(ROOM, d);
    expect(JSON.parse(await handlers.readBoard({ roomId: ROOM }))).toEqual({
      status: "ok", revision: 3, elements: [{ id: "a", type: "rectangle" }], screens: [],
    });
    expect(d.read).toHaveBeenCalledWith(ROOM);
  });

  it("refuses another room and bad input", async () => {
    const d = deps();
    const handlers = createBoardHandlers(ROOM, d);
    expect(JSON.parse(await handlers.readBoard({ roomId: OTHER }))).toEqual({ status: "error" });
    expect(JSON.parse(await handlers.readBoard({ roomId: "nope" }))).toEqual({ status: "error" });
    expect(JSON.parse(await handlers.saveBoard({ roomId: ROOM, expectedRevision: -1, document: "{}" }))).toEqual({ status: "error" });
    expect(d.read).not.toHaveBeenCalled();
    expect(d.save).not.toHaveBeenCalled();
  });

  it("saves a valid document with the expected revision", async () => {
    const d = deps();
    const handlers = createBoardHandlers(ROOM, d);
    const document = JSON.stringify({ version: 1, elements: [{ id: "a", type: "rectangle", x: 1 }], screens: [] });
    expect(JSON.parse(await handlers.saveBoard({ roomId: ROOM, expectedRevision: 3, document }))).toEqual({ status: "saved", revision: 4 });
    expect(d.save).toHaveBeenCalledWith(ROOM, 3, [{ id: "a", type: "rectangle", x: 1 }], []);
  });

  it("rejects a document the web couldn't load", async () => {
    const d = deps();
    const handlers = createBoardHandlers(ROOM, d);
    const document = JSON.stringify({ version: 2, elements: [], screens: [] });
    expect(JSON.parse(await handlers.saveBoard({ roomId: ROOM, expectedRevision: 3, document }))).toEqual({ status: "error" });
    expect(d.save).not.toHaveBeenCalled();
  });

  it("turns a thrown server action into an error", async () => {
    const d = deps();
    d.read.mockRejectedValueOnce(new Error("offline"));
    expect(JSON.parse(await createBoardHandlers(ROOM, d).readBoard({ roomId: ROOM }))).toEqual({ status: "error" });
  });
});
