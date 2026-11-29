import type { convertToExcalidrawElements } from "@excalidraw/excalidraw";
import type { WalyDrawingResult } from "@meld/contracts";

type Bounds = readonly [left: number, top: number, right: number, bottom: number];
export type DrawingPoint = { x: number; y: number };
type Skeleton = NonNullable<Parameters<typeof convertToExcalidrawElements>[0]>;

const WIDTH = 240;
const HEIGHT = 120;
const COLUMN_STEP = 340;
const ROW_STEP = 210;
const MARGIN = 80;

const shapes = {
  box: "rectangle",
  decision: "diamond",
  terminal: "ellipse",
  note: "rectangle",
} as const;

export function walyDrawingAnchor(taskId: string): string {
  return `waly-${taskId}:title`;
}

export function drawingPosition(
  origin: DrawingPoint, width: number, height: number, occupied: readonly Bounds[],
): DrawingPoint {
  if (occupied.length === 0) return origin;
  const left = Math.min(...occupied.map(([x]) => x));
  const top = Math.min(...occupied.map(([, y]) => y));
  const right = Math.max(...occupied.map(([, , x]) => x));
  const bottom = Math.max(...occupied.map(([, , , y]) => y));
  const candidates = [
    origin,
    { x: right + MARGIN, y: origin.y },
    { x: origin.x, y: bottom + MARGIN },
    { x: left - MARGIN - width, y: origin.y },
    { x: origin.x, y: top - MARGIN - height },
  ];
  return candidates.filter(({ x, y }) => occupied.every(([x1, y1, x2, y2]) =>
    x + width + MARGIN <= x1 || x - MARGIN >= x2 || y + height + MARGIN <= y1 || y - MARGIN >= y2,
  )).reduce((closest, point) =>
    Math.hypot(point.x - origin.x, point.y - origin.y) < Math.hypot(closest.x - origin.x, closest.y - origin.y)
      ? point : closest,
  { x: right + MARGIN, y: origin.y });
}

export function drawingSkeleton(taskId: string, drawing: WalyDrawingResult): Skeleton {
  const nodeId = (id: string) => `waly-${taskId}:node:${id}`;
  const firstColumn = Math.min(...drawing.nodes.map((node) => node.column));
  const firstRow = Math.min(...drawing.nodes.map((node) => node.row));
  return [
    { type: "text", id: walyDrawingAnchor(taskId), x: 0, y: 0, text: drawing.title, fontSize: 26 },
    ...drawing.nodes.map((node) => ({
      type: shapes[node.shape],
      id: nodeId(node.id),
      x: (node.column - firstColumn) * COLUMN_STEP,
      y: 64 + (node.row - firstRow) * ROW_STEP,
      width: WIDTH,
      height: HEIGHT,
      ...(node.shape === "note" ? { strokeStyle: "dashed" as const } : {}),
      label: { text: node.label, fontSize: 18 },
    })),
    ...drawing.edges.map((edge) => ({
      type: "arrow" as const,
      id: `waly-${taskId}:edge:${edge.from}:${edge.to}`,
      x: 0,
      y: 0,
      start: { id: nodeId(edge.from) },
      end: { id: nodeId(edge.to) },
      ...(edge.label ? { label: { text: edge.label, fontSize: 16 } } : {}),
    })),
  ];
}
