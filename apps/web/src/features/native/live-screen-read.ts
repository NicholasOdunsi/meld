import { z } from "zod";
import { DesignScreenActionSchema, FORM_FACTORS, resolveActionTargets } from "@meld/prototype";
import { SCREEN_KINDS, ScreenSourceSchema } from "@meld/screen-runtime/source";
import { createClient } from "@/lib/supabase/server";
import { designScreenIdFromBoardId } from "@/features/canvas-excalidraw/live/live-source";
import { fetchCanvasLayoutsById } from "@/features/design/canvas-screen-reader";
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
    const [record] = await readDesignScreens(client, roomId, [screenId], false);
    return record;
  } catch {
    return { status: "error" };
  }
}

export const FlowIds = z.array(BoardId).min(1).max(12);

// Flow members are design screens. Board-only ids still use the single open's conversion path.
export async function readLiveFlow(roomId: string, ids: string[], headers: Headers): Promise<LiveScreenRecord[]> {
  if (!Id.safeParse(roomId).success || !FlowIds.safeParse(ids).success) return ids.map(() => ({ status: "error" }));
  try {
    return await readDesignScreens(await createClient(headers), roomId, ids.map(designScreenIdFromBoardId), true);
  } catch {
    return ids.map(() => ({ status: "error" }));
  }
}

async function readDesignScreens(
  client: Awaited<ReturnType<typeof createClient>>, roomId: string, ids: (string | null)[], flow: boolean,
): Promise<LiveScreenRecord[]> {
  const wanted = ids.filter((id): id is string => id !== null);
  if (!wanted.length) return ids.map(() => ({ status: "absent" }));
  const rows = await client.from("design_screens")
    .select("id, name, state, current_version_id, form_factor, layout_id, screen_key")
    .eq("room_id", roomId).is("deleted_at", null).in("id", wanted);
  if (rows.error) throw rows.error;
  const screens = z.array(ScreenRow.extend({ screen_key: z.string().nullable() })).parse(rows.data);
  const byId = new Map(screens.map(row => [row.id, row]));
  const versionIds = screens.flatMap(row => row.current_version_id ? [row.current_version_id] : []);
  const versions = new Map<string, z.infer<typeof VersionRow>>();
  if (versionIds.length) {
    const result = await client.from("design_screen_versions")
      .select("id, screen_id, source_kind, files, entry, markup, styles, script, actions_json")
      .eq("room_id", roomId).in("id", versionIds);
    if (result.error) throw result.error;
    for (const row of z.array(VersionRow).parse(result.data)) versions.set(row.id, row);
  }
  const legacy = screens.filter(row => row.current_version_id && versions.get(row.current_version_id)?.source_kind === "legacy");
  // The flow resolves its own keys. Other keys stay on the action for the Mac to follow.
  let keys: z.infer<typeof KeyRow>[] = screens;
  if (!flow && legacy.length) {
    const result = await client.from("design_screens").select("id, screen_key").eq("room_id", roomId).is("deleted_at", null);
    if (result.error) throw result.error;
    keys = z.array(KeyRow).parse(result.data);
  }
  const keyToScreenId = new Map(keys.flatMap(row => row.screen_key ? [[row.screen_key, row.id] as const] : []));
  const result = await fetchCanvasLayoutsById(client, roomId, legacy.flatMap(row => row.layout_id ? [row.layout_id] : []), keyToScreenId);
  if (!result.ok) return ids.map(() => ({ status: "error" }));
  const layouts = result.data;
  return ids.map((id): LiveScreenRecord => {
    const screen = id && byId.get(id);
    if (!screen) return { status: flow ? "absent" : "error" };
    const version = screen.current_version_id && versions.get(screen.current_version_id);
    if (screen.state !== "built" || !version || version.screen_id !== screen.id) return { status: "error" };
    const base = { versionId: version.id, screenId: screen.id };
    if (version.source_kind !== "legacy") {
      const source = ScreenSourceSchema.safeParse({
        kind: version.source_kind, files: version.files, entry: version.entry,
      });
      if (!source.success) return { status: "error" };
      return { status: "ok", ...base, legacy: false, source: source.data };
    }
    if (version.markup === null || version.styles === null) return { status: "error" };
    const layout = screen.layout_id ? layouts.get(screen.layout_id)?.layout ?? null : null;
    return {
      status: "ok",
      ...base,
      legacy: true,
      name: screen.name,
      formFactor: screen.form_factor,
      preview: {
        markup: version.markup,
        styles: version.styles,
        script: version.script,
        actions: resolveActionTargets(version.actions_json ?? [], { keyToScreenId }),
      },
      layout,
    };
  });
}
