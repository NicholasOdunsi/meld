import { convertToExcalidrawElements, getCommonBounds, newElementWith } from "@excalidraw/excalidraw";
import type { ExcalidrawElement } from "@excalidraw/excalidraw/element/types";
import type { WalyDrawingResult } from "@meld/contracts";

import { drawingPosition, drawingSkeleton, type DrawingPoint } from "./waly-drawing-layout";

export function createDrawingElements(taskId: string, drawing: WalyDrawingResult, near: DrawingPoint,
                                      existing: readonly ExcalidrawElement[]) {
  const elements = convertToExcalidrawElements(drawingSkeleton(taskId, drawing), { regenerateIds: false });
  const [left, top, right, bottom] = getCommonBounds(elements);
  const occupied = existing.filter((element) => !element.isDeleted).map((element) => getCommonBounds([element]));
  const position = drawingPosition(near, right - left, bottom - top, occupied);
  return elements.map((element) => newElementWith(element, {
    x: element.x + position.x - left,
    y: element.y + position.y - top,
  }));
}
