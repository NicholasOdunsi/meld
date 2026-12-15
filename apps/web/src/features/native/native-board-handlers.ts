import { z } from "zod";
import { decodeBoard, MAX_SAVED_BYTES } from "@/features/canvas-excalidraw/board-persistence";
import type { readRoomExcalidrawBoard, saveRoomExcalidrawBoard } from "@/features/canvas-excalidraw/room-board-actions";

// The Mac app's native Canvas reads and saves the same board the web Canvas
// does, through the same server actions. Answers are JSON strings so Swift
// decodes exactly what was sent.
export type BoardHandlerDeps = {
  read: typeof readRoomExcalidrawBoard;
  save: typeof saveRoomExcalidrawBoard;
  readWalyDrawing: (roomId: string, taskId: string) => Promise<unknown>;
};

const ReadInput = z.object({ roomId: z.string().uuid() }).strict();
export const BoardSaveBody = z.object({
  expectedRevision: z.number().int().min(0),
  document: z.string().max(MAX_SAVED_BYTES).transform((raw, ctx) => {
    const board = decodeBoard(raw);
    if (board) return board;
    ctx.addIssue({ code: "custom", message: "Invalid board" });
    return z.NEVER;
  }),
}).strict();
const SaveInput = BoardSaveBody.extend(ReadInput.shape);
const DrawingInput = z.object({
  roomId: z.string().uuid(),
  taskId: z.string().uuid(),
}).strict();
const ERROR = JSON.stringify({ status: "error" });

export function createBoardHandlers(roomId: string, deps: BoardHandlerDeps) {
  return {
    async readBoard(input: unknown): Promise<string> {
      const parsed = ReadInput.safeParse(input);
      if (!parsed.success || parsed.data.roomId !== roomId) return ERROR;
      try {
        return JSON.stringify(await deps.read(roomId));
      } catch {
        return ERROR;
      }
    },
    async saveBoard(input: unknown): Promise<string> {
      const parsed = SaveInput.safeParse(input);
      if (!parsed.success || parsed.data.roomId !== roomId) return ERROR;
      const board = parsed.data.document;
      try {
        return JSON.stringify(await deps.save(roomId, parsed.data.expectedRevision, board.elements, board.screens));
      } catch {
        return ERROR;
      }
    },
    async walyDrawingResult(input: unknown): Promise<string> {
      const parsed = DrawingInput.safeParse(input);
      if (!parsed.success || parsed.data.roomId !== roomId) return ERROR;
      try {
        const result = await deps.readWalyDrawing(roomId, parsed.data.taskId);
        return JSON.stringify(result) ?? ERROR;
      } catch {
        return ERROR;
      }
    },
  };
}
