import { z } from "zod";
import { DesignScreenActionSchema, FORM_FACTORS, type PrototypeLayout } from "@meld/prototype";
import { ScreenSourceSchema, type ScreenSource } from "@meld/screen-runtime/source";
import type { CanvasScreen } from "@/features/design/canvas-screen-reader";
import { buildFramePreviewDoc } from "@/features/canvas/screen-preview-doc";

// One live open, after the single read. `legacy` is the markup/styles version the
// board used to rebuild with a second (and a third) server action.
export type LiveReadResult =
  | { status: "ok"; versionId: string; screenId: string; legacy: boolean; source: ScreenSource }
  | { status: "absent" }
  | { status: "error" };

const Id = z.string().uuid();
const LayoutSchema = z.object({
  id: Id,
  shellMarkup: z.string(),
  shellStyles: z.string(),
  actions: z.array(DesignScreenActionSchema),
}).strict();

// A plain union: two of these share status "ok" (told apart by `legacy`), which a
// discriminated union on "status" refuses to build.
export const LiveScreenRecordSchema = z.union([
  z.object({
    status: z.literal("ok"),
    versionId: Id,
    screenId: Id,
    legacy: z.literal(false),
    source: ScreenSourceSchema,
  }).strict(),
  z.object({
    status: z.literal("ok"),
    versionId: Id,
    screenId: Id,
    legacy: z.literal(true),
    name: z.string(),
    formFactor: z.enum(FORM_FACTORS),
    preview: z.object({
      markup: z.string(),
      styles: z.string(),
      script: z.string().nullable(),
      actions: z.array(DesignScreenActionSchema),
    }).strict(),
    layout: LayoutSchema.nullable(),
  }).strict(),
  z.object({ status: z.literal("absent") }).strict(),
  z.object({ status: z.literal("error") }).strict(),
]);

export type LiveScreenRecord = z.infer<typeof LiveScreenRecordSchema>;

// The same document `loadLegacy` built: the screen's markup, its shell, and the
// page's theme. One read already carried the pieces; nothing else is fetched.
export function toLiveRead(record: LiveScreenRecord, themeCss: string, componentCss = ""): LiveReadResult {
  if (record.status !== "ok") return record;
  if (!record.legacy) {
    return {
      status: "ok", versionId: record.versionId, screenId: record.screenId, legacy: false, source: record.source,
    };
  }
  const screen: CanvasScreen = {
    id: record.screenId,
    name: record.name,
    canvasX: 0,
    canvasY: 0,
    flowNodeId: null,
    state: "built",
    screenKey: null,
    formFactor: record.formFactor,
    preview: record.preview,
    layout: record.layout as PrototypeLayout | null,
    layoutKey: null,
    layoutName: null,
  };
  const html = buildFramePreviewDoc(screen, themeCss, componentCss);
  if (!html) return { status: "error" };
  return {
    status: "ok",
    versionId: record.versionId,
    screenId: record.screenId,
    legacy: true,
    source: { kind: "html", files: { "index.html": html }, entry: "index.html" },
  };
}

export const LiveFlowSchema = z.object({ records: z.array(LiveScreenRecordSchema).max(12) }).strict();
