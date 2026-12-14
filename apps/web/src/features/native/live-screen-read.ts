import { z } from "zod";
import { DesignScreenActionSchema, FORM_FACTORS, resolveActionTargets } from "@meld/prototype";
import { SCREEN_KINDS, ScreenSourceSchema } from "@meld/screen-runtime/source";
import { createClient } from "@/lib/supabase/server";
import { designScreenIdFromBoardId } from "@/features/canvas-excalidraw/live/live-source";
import type { LiveScreenRecord } from "./live-screen-payload";

const Id = z.string().uuid();
const BoardId = z.string().regex(/^[a-z][a-z0-9_-]{0,63}$/);
const FormFactor = z.enum(FORM_FACTORS);

const ScreenRow = z.object({
  id: Id,
  name: z.string(),
  state: z.enum(["empty", "built"]),
  current_version_id: Id.nullable(),
  form_factor: FormFactor,
  layout_id: Id.nullable(),
}).strict();

const VersionRow = z.object({
  id: Id,
  screen_id: Id,
  source_kind: z.enum(["legacy", ...SCREEN_KINDS]),
  files: z.unknown().nullable(),
  entry: z.string().nullable(),
  markup: z.string().nullable(),
  styles: z.string().nullable(),
  script: z.string().nullable(),
  actions_json: z.array(DesignScreenActionSchema).nullable(),
}).strict();

const KeyRow = z.object({ id: Id, screen_key: z.string().nullable() }).strict();
const LayoutRow = z.object({
  id: Id,
  current_version_id: Id.nullable(),
}).strict();
const LayoutVersionRow = z.object({
  id: Id,
  layout_id: Id,
  shell_markup: z.string(),
  shell_styles: z.string(),
  actions_json: z.array(DesignScreenActionSchema),
}).strict();

// The screen, its current version, and (for a legacy version) the shell, in one
// request. Room membership is the Supabase session's RLS, the same check the
// server actions used. There is no second read to confirm the version: the
// version id in this response is the one open compiles.
export async function readLiveScreen(
  roomId: string,
  boardScreenId: string,
  responseHeaders = new Headers(),
): Promise<LiveScreenRecord> {
  if (!Id.safeParse(roomId).success || !BoardId.safeParse(boardScreenId).success) return { status: "error" };
  try {
    const client = await createClient(responseHeaders);
    let screenId = designScreenIdFromBoardId(boardScreenId);
    if (!screenId) {
      const mapped = await client.rpc("read_canvas_board_conversion", {
        target_room_id: roomId, board_screen_key: boardScreenId,
      });
      if (mapped.error) return { status: "error" };
      const parsed = Id.nullable().safeParse(mapped.data);
      if (!parsed.success) return { status: "error" };
      if (!parsed.data) return { status: "absent" };
      screenId = parsed.data;
    }
    const screenQuery = await client.from("design_screens")
      .select("id, name, state, current_version_id, form_factor, layout_id")
      .eq("id", screenId).eq("room_id", roomId).is("deleted_at", null).maybeSingle();
    const screen = ScreenRow.safeParse(screenQuery.data);
    if (screenQuery.error || !screen.success || screen.data.state !== "built" || !screen.data.current_version_id) {
      return { status: "error" };
    }
    const versionQuery = await client.from("design_screen_versions")
      .select("id, screen_id, source_kind, files, entry, markup, styles, script, actions_json")
      .eq("id", screen.data.current_version_id).eq("room_id", roomId).eq("screen_id", screenId).maybeSingle();
    const version = VersionRow.safeParse(versionQuery.data);
    if (versionQuery.error || !version.success || version.data.screen_id !== screen.data.id) return { status: "error" };
    const base = { versionId: version.data.id, screenId: screen.data.id };
    if (version.data.source_kind !== "legacy") {
      const source = ScreenSourceSchema.safeParse({
        kind: version.data.source_kind, files: version.data.files, entry: version.data.entry,
      });
      if (!source.success) return { status: "error" };
      return { status: "ok", ...base, legacy: false, source: source.data };
    }
    if (version.data.markup === null || version.data.styles === null) return { status: "error" };
    const keysQuery = await client.from("design_screens")
      .select("id, screen_key").eq("room_id", roomId).is("deleted_at", null);
    if (keysQuery.error) return { status: "error" };
    const keys = z.array(KeyRow).safeParse(keysQuery.data);
    if (!keys.success) return { status: "error" };
    const keyToScreenId = new Map(keys.data.flatMap((row) => row.screen_key ? [[row.screen_key, row.id] as const] : []));
    const layout = await readLayout(client, roomId, screen.data.layout_id, keyToScreenId);
    if (layout === "error") return { status: "error" };
    return {
      status: "ok",
      ...base,
      legacy: true,
      name: screen.data.name,
      formFactor: screen.data.form_factor,
      preview: {
        markup: version.data.markup,
        styles: version.data.styles,
        script: version.data.script,
        actions: resolveActionTargets(version.data.actions_json ?? [], { keyToScreenId }),
      },
      layout,
    };
  } catch {
    return { status: "error" };
  }
}

type Client = Awaited<ReturnType<typeof createClient>>;
type Shell = Extract<LiveScreenRecord, { legacy: true }>["layout"];

async function readLayout(
  client: Client,
  roomId: string,
  layoutId: string | null,
  keyToScreenId: ReadonlyMap<string, string>,
): Promise<Shell | "error"> {
  if (!layoutId) return null;
  const layoutQuery = await client.from("design_layouts")
    .select("id, current_version_id").eq("id", layoutId).eq("room_id", roomId).is("deleted_at", null).maybeSingle();
  if (layoutQuery.error) return "error";
  const layout = LayoutRow.safeParse(layoutQuery.data);
  if (!layout.success || !layout.data.current_version_id) return null;
  const versionQuery = await client.from("design_layout_versions")
    .select("id, layout_id, shell_markup, shell_styles, actions_json")
    .eq("id", layout.data.current_version_id).eq("room_id", roomId).maybeSingle();
  if (versionQuery.error) return "error";
  const version = LayoutVersionRow.safeParse(versionQuery.data);
  if (!version.success || version.data.layout_id !== layout.data.id) return null;
  return {
    id: layout.data.id,
    shellMarkup: version.data.shell_markup,
    shellStyles: version.data.shell_styles,
    actions: resolveActionTargets(version.data.actions_json, { keyToScreenId }),
  };
}
