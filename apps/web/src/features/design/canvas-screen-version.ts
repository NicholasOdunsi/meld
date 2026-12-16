import { z } from "zod";
import { SCREEN_KINDS, ScreenFilesSchema } from "@meld/screen-runtime/source";
import type { createClient } from "@/lib/supabase/server";

const Id = z.string().uuid();
export const Links = z.array(z.string().regex(/^[a-z][a-z0-9_-]{0,63}$/)).max(100);
export const SavedRow = z.discriminatedUnion("status", [
  z.object({ status: z.literal("saved"), versionId: Id }),
  z.object({ status: z.literal("conflict"), versionId: Id.nullable() }),
]);

export const ScreenVersionBody = z.object({
  baseVersionId: Id.nullable(),
  files: ScreenFilesSchema,
  links: Links.default([]),
  kind: z.enum(SCREEN_KINDS).optional(),
  entry: z.string().optional(),
}).strict().refine(({ entry, files }) => entry === undefined || Object.hasOwn(files, entry));

export type SaveScreenVersionResult = z.infer<typeof SavedRow> | { status: "error" };

// The server action and the Mac route share one write. The RPC checks edit access,
// generation in progress and the expected version while holding the screen lock.
export async function writeScreenVersion(
  client: Awaited<ReturnType<typeof createClient>>,
  screenId: string,
  body: z.infer<typeof ScreenVersionBody>,
): Promise<SaveScreenVersionResult> {
  const { data, error } = await client.rpc("save_canvas_screen_version", {
    target_screen_id: screenId, base_version: body.baseVersionId, new_files: body.files,
    new_links: body.links, new_kind: body.kind ?? null, new_entry: body.entry ?? null,
  });
  if (error) throw new Error(error.message);
  const parsed = SavedRow.safeParse(data);
  return parsed.success ? parsed.data : { status: "error" };
}
