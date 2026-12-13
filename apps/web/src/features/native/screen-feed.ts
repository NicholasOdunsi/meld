"use server";

import { z } from "zod";
import { isRoomFakeEnabled } from "@/features/rooms/e2e-gate";
import { createClient } from "@/lib/supabase/server";
import { screenLinks, type LinkAction, type ScreenLink } from "./screen-links";

export type ScreenFeedRow = {
  id: string;
  name: string;
  state: "empty" | "built";
  updating: boolean;
  currentVersionId: string | null;
  formFactor: "mobile" | "tablet" | "desktop";
  createdAt: string;
  generationTaskId?: string | null;
  /** The Orion reply that proposed this screen; links it to a Star. */
  sourceMessageId?: string | null;
  /** The key other screens' buttons use to open this one. */
  screenKey?: string | null;
  /** Where this screen's buttons lead, by screen key. */
  links?: ScreenLink[];
};

const Row = z.object({
  id: z.string().uuid(),
  name: z.string(),
  state: z.enum(["empty", "built"]),
  updating: z.boolean(),
  current_version_id: z.string().uuid().nullable(),
  form_factor: z.enum(["mobile", "tablet", "desktop"]),
  created_at: z.string(),
  screen_key: z.string().nullable(),
  layout_id: z.string().uuid().nullable(),
});

const LinkActionRow = z.object({ label: z.string(), targetScreenKey: z.string().nullable().optional() });

const VersionRow = z.object({
  id: z.string().uuid(),
  screen_id: z.string().uuid(),
  actions_json: z.array(LinkActionRow).catch([]),
  source_kind: z.enum(["legacy", "html", "react"]).catch("legacy"),
  links: z.array(z.string()).nullable().catch([]),
});

const LayoutRow = z.object({ id: z.string().uuid(), current_version_id: z.string().uuid().nullable() });
const LayoutVersionRow = z.object({
  id: z.string().uuid(),
  layout_id: z.string().uuid(),
  actions_json: z.array(LinkActionRow).catch([]),
});

type Supabase = Awaited<ReturnType<typeof createClient>>;
type FeedRow = z.infer<typeof Row>;

// The current version of each screen: its actions (legacy) or its links (html/react).
// A failed read only means no links.
async function readVersions(supabase: Supabase, roomId: string, rows: FeedRow[]) {
  const byId = new Map<string, z.infer<typeof VersionRow>>();
  const ids = rows.flatMap((row) => (row.current_version_id ? [row.current_version_id] : []));
  if (ids.length === 0) return byId;
  const { data, error } = await supabase
    .from("design_screen_versions")
    .select("id,screen_id,actions_json,source_kind,links")
    .eq("room_id", roomId)
    .in("id", ids);
  if (error) return byId;
  const parsed = z.array(VersionRow).safeParse(data ?? []);
  if (parsed.success) for (const version of parsed.data) byId.set(version.id, version);
  return byId;
}

// Each shared layout's own actions (its nav links), by layout id. A failed read only means no layout links.
async function readLayoutActions(supabase: Supabase, roomId: string, rows: FeedRow[]) {
  const byLayout = new Map<string, LinkAction[]>();
  const layoutIds = [...new Set(rows.flatMap((row) => (row.layout_id ? [row.layout_id] : [])))];
  if (layoutIds.length === 0) return byLayout;
  const { data: layouts, error } = await supabase
    .from("design_layouts")
    .select("id,current_version_id")
    .eq("room_id", roomId)
    .is("deleted_at", null)
    .in("id", layoutIds);
  if (error) return byLayout;
  const parsedLayouts = z.array(LayoutRow).safeParse(layouts ?? []);
  if (!parsedLayouts.success) return byLayout;
  const versionIds = parsedLayouts.data.flatMap((layout) => (layout.current_version_id ? [layout.current_version_id] : []));
  if (versionIds.length === 0) return byLayout;
  const { data: versions, error: versionError } = await supabase
    .from("design_layout_versions")
    .select("id,layout_id,actions_json")
    .eq("room_id", roomId)
    .in("id", versionIds);
  if (versionError) return byLayout;
  const parsedVersions = z.array(LayoutVersionRow).safeParse(versions ?? []);
  if (!parsedVersions.success) return byLayout;
  const current = new Map(parsedLayouts.data.map((layout) => [layout.id, layout.current_version_id] as const));
  for (const version of parsedVersions.data) {
    if (current.get(version.layout_id) === version.id) byLayout.set(version.layout_id, version.actions_json);
  }
  return byLayout;
}

export async function listRoomScreenFeed(roomId: string): Promise<ScreenFeedRow[]> {
  if (!z.string().uuid().safeParse(roomId).success) return [];
  try {
    if (isRoomFakeEnabled()) {
      const { fakeListRoomDesignScreens } = await import("@/features/rooms/e2e-fake");
      const rows = await fakeListRoomDesignScreens(roomId);
      return rows.map((row) => ({
        id: row.id, name: row.name, state: row.state, updating: row.updating,
        currentVersionId: row.current_version_id, formFactor: "mobile" as const,
        createdAt: new Date(0).toISOString(), screenKey: null, links: [],
      }));
    }
    const supabase = await createClient(new Headers());
    const { data, error } = await supabase
      .from("design_screens")
      .select("id,name,state,updating,current_version_id,form_factor,created_at,screen_key,layout_id")
      .eq("room_id", roomId)
      .is("deleted_at", null)
      .order("created_at", { ascending: true });
    if (error) return [];
    const parsed = z.array(Row).safeParse(data ?? []);
    if (!parsed.success) return [];
    // The generation table is participant-scoped. This association lets the
    // stream distinguish a build in progress from an empty flow placeholder.
    const { data: generations, error: generationError } = await supabase
      .from("design_screen_generations")
      .select("screen_id,task_id,created_at")
      .eq("room_id", roomId)
      .order("created_at", { ascending: true });
    const generationByScreen = new Map<string, string>();
    if (!generationError) {
      const generationRows = z.array(z.object({ screen_id: z.string().uuid(), task_id: z.string().uuid(), created_at: z.string() })).safeParse(generations ?? []);
      if (generationRows.success) {
        for (const generation of generationRows.data) generationByScreen.set(generation.screen_id, generation.task_id);
      }
    }
    // Which Orion reply asked for each screen. A failure only means no Star link.
    const sourceByScreen = new Map<string, string>();
    const { data: sources, error: sourceError } = await supabase
      .rpc("list_design_screen_sources", { target_room_id: roomId });
    if (!sourceError) {
      const sourceRows = z.array(z.object({ screen_id: z.string().uuid(), message_id: z.string().uuid() })).safeParse(sources ?? []);
      if (sourceRows.success) for (const source of sourceRows.data) sourceByScreen.set(source.screen_id, source.message_id);
    }
    const versions = await readVersions(supabase, roomId, parsed.data);
    const layoutActions = await readLayoutActions(supabase, roomId, parsed.data);
    const nameByKey = new Map(parsed.data.flatMap((row) => (row.screen_key ? [[row.screen_key, row.name] as const] : [])));
    return parsed.data.map((row) => {
      const version = row.current_version_id ? versions.get(row.current_version_id) : undefined;
      const links = version && version.screen_id === row.id
        ? screenLinks({
          sourceKind: version.source_kind,
          actions: version.actions_json,
          layoutActions: row.layout_id ? layoutActions.get(row.layout_id) ?? [] : [],
          links: version.links ?? [],
          nameByKey,
        })
        : [];
      return {
        id: row.id, name: row.name, state: row.state, updating: row.updating,
        currentVersionId: row.current_version_id, formFactor: row.form_factor,
        createdAt: row.created_at,
        generationTaskId: generationByScreen.get(row.id) ?? null,
        sourceMessageId: sourceByScreen.get(row.id) ?? null,
        screenKey: row.screen_key,
        links,
      };
    });
  } catch {
    return [];
  }
}
