import { z } from "zod";
import { FORM_FACTORS } from "./form-factor";

// 96 + 32 + 32 = 160 KiB of content, comfortably inside the connector's
// 256 KiB MAX_RESULT_BYTES once the JSON envelope and action list are added.
export const MAX_SCREEN_MARKUP_BYTES = 96 * 1024;
export const MAX_SCREEN_STYLES_BYTES = 32 * 1024;
export const MAX_SCREEN_SCRIPT_BYTES = 32 * 1024;
export const MAX_SCREEN_ACTIONS = 40;
// Mirrors canvas_screen_files_valid in Supabase: 1-20 files, safe relative paths.
export const MAX_CANVAS_FILES = 20;
export const CANVAS_PATH_PATTERN = "^[A-Za-z0-9_][A-Za-z0-9_./-]{0,119}$";
const CanvasPathSchema = z.string().regex(new RegExp(CANVAS_PATH_PATTERN)).refine(
  (path) => !path.includes(".."),
  "Canvas paths cannot contain ..",
);

const encoder = new TextEncoder();

// Budgets are in bytes because that is what the transport caps, and a string's
// length is not its size once the model emits an emoji or a curly quote.
function byteLength(value: string): number {
  return encoder.encode(value).length;
}

function bounded(limit: number) {
  return z.string().refine((value) => byteLength(value) <= limit, {
    message: `exceeds ${limit} bytes`,
  });
}

export const DesignScreenActionSchema = z
  .object({
    // Stable and opaque: markup references it as data-meld-action, so it must
    // survive a screen rename.
    id: z
      .string()
      .trim()
      .regex(/^[a-z][a-z0-9_-]{0,63}$/),
    label: z.string().trim().min(1).max(80),
    // The other screen's `screenKey` this control navigates to. Symbolic --
    // the generator never has to know a sibling screen's UUID, and forward
    // references (linking to a screen that doesn't exist yet) heal once that
    // screen materializes. The read path resolves it to a screen id.
    targetScreenKey: z.string().trim().min(1).max(64).nullable().optional(),
    // The resolved target screen, or null for "not linked yet" -- a legal state,
    // not a validation failure. Filled by the reader's resolution pass (key
    // resolution against `targetScreenKey`); also how legacy rows expressed a
    // link directly.
    targetScreenId: z.string().uuid().nullable().default(null),
  })
  .strict();
export type DesignScreenAction = z.infer<typeof DesignScreenActionSchema>;

const LayoutSlug = z.string().trim().regex(/^[a-z][a-z0-9_-]{0,63}$/);

// A screen either reuses an already-materialized shared layout by key, or
// declares a brand-new shell for the materializer to create -- never both,
// never neither. The wire shape mirrors the materializer
// (supabase/migrations/202608150013_materialize_layouts.sql:196-259) exactly;
// field names here are load-bearing, not cosmetic.
export const DesignScreenLayoutDirectiveSchema = z
  .object({
    reuse: z.object({ layoutKey: LayoutSlug }).strict().nullable(),
    create: z
      .object({
        layoutKey: LayoutSlug,
        name: z.string().trim().min(1).max(120).nullable(),
        // Must carry a slot or the shell can never wrap content (matches the
        // materializer's data-meld-slot gate); the renderer's injectSlot is
        // the stricter exactly-one-empty-slot check at compose time.
        shellMarkup: bounded(MAX_SCREEN_MARKUP_BYTES).refine((m) => m.includes("data-meld-slot"), {
          message: "shellMarkup must contain a data-meld-slot element",
        }),
        shellStyles: bounded(MAX_SCREEN_STYLES_BYTES).nullable(),
        actions: z.array(DesignScreenActionSchema).max(MAX_SCREEN_ACTIONS),
      })
      .strict()
      .nullable(),
  })
  .strict()
  .refine((d) => (d.reuse === null) !== (d.create === null), {
    message: "exactly one of reuse/create must be set",
  });
export type DesignScreenLayoutDirective = z.infer<typeof DesignScreenLayoutDirectiveSchema>;

export const DesignScreenPayloadSchema = z
  .object({
    // The screen naming itself, so other screens' actions can target it by
    // key. Optional so already-persisted payloads and hand-written literals
    // (e2e fakes, tests) that predate keyed linking still parse; the
    // model-facing requirement (every generated screen must have one) is
    // enforced by the connector's response schema, not here.
    screenKey: z
      .string()
      .trim()
      .regex(/^[a-z][a-z0-9_-]{0,63}$/)
      .optional(),
    // The screen's human display name (the page title). Optional so
    // already-persisted payloads, e2e fakes, and hand-written literals that
    // predate named screens still parse; the model-facing requirement (every
    // generated screen must emit one) is enforced by the connector's response
    // schema, not here. Bounds mirror design_screens.name (1-120, trimmed).
    name: z.string().trim().min(1).max(120).optional(),
    // The device form factor this screen is designed for, so the canvas frame is
    // created at the right size. Optional -- absent falls back to the default
    // form factor at read time.
    formFactor: z.enum(FORM_FACTORS).optional(),
    markup: bounded(MAX_SCREEN_MARKUP_BYTES),
    styles: bounded(MAX_SCREEN_STYLES_BYTES),
    // Kept string-compatible for already-persisted versions. New generation
    // requires null, and the safety/assembly gates reject nonempty legacy code.
    script: bounded(MAX_SCREEN_SCRIPT_BYTES).nullable(),
    // Canvas screens keep html/react source files. Optional so legacy payloads
    // still parse; the materializer writes these files instead of converting
    // a Canvas screen back to markup.
    sourceKind: z.enum(["html", "react"]).optional(),
    files: z.record(CanvasPathSchema, z.string())
      .refine((files) => {
        const count = Object.keys(files).length;
        return count >= 1 && count <= MAX_CANVAS_FILES;
      }, "A Canvas screen has 1-20 files")
      .optional(),
    entry: CanvasPathSchema.optional(),
    actions: z.array(DesignScreenActionSchema).max(MAX_SCREEN_ACTIONS),
    // Which shared shell this screen belongs to, or null/absent for a
    // standalone screen. Absent so already-persisted payloads (predating
    // shared layouts) still parse; see DesignScreenLayoutDirectiveSchema.
    // `.catch(null)` makes a malformed directive non-fatal: the connector
    // validates the whole batch before writing anything
    // (task-executor.ts), so one screen's bad layout (slotless shell, or
    // both/neither of reuse+create -- the JSON schema can emit the latter
    // two since it can't express XOR) must degrade to "no layout" rather
    // than fail every screen in the batch. The materializer
    // (202608150013_materialize_layouts.sql) already tolerates a missing
    // layout per screen -- this restores that graceful skip instead of
    // short-circuiting it with an all-or-nothing parse failure.
    layout: DesignScreenLayoutDirectiveSchema.nullable().optional().catch(null),
  })
  .strict()
  .superRefine((payload, ctx) => {
    if (payload.files && (!payload.sourceKind || !payload.entry || !Object.hasOwn(payload.files, payload.entry))) {
      ctx.addIssue({
        code: "custom",
        message: "Canvas files need a sourceKind and an entry among them",
        path: ["files"],
      });
    }
    const seen = new Set<string>();
    for (const [index, action] of payload.actions.entries()) {
      if (seen.has(action.id)) {
        ctx.addIssue({
          code: "custom",
          message: `Duplicate action id: ${action.id}`,
          path: ["actions", index, "id"],
        });
      }
      seen.add(action.id);
    }
  });
export type DesignScreenPayload = z.infer<typeof DesignScreenPayloadSchema>;

// A generation call returns 1..N screens (a login screen -> 1; "the onboarding
// flow" -> several), each wiring up to the others by `targetScreenKey`. Capped
// so a batch stays within the connector's result-size limit alongside the
// JSON envelope.
export const SCREEN_BATCH_MAX = 12;

export const DesignScreenBatchSchema = z.object({
  screens: z.array(DesignScreenPayloadSchema).min(1).max(SCREEN_BATCH_MAX),
});
export type DesignScreenBatch = z.infer<typeof DesignScreenBatchSchema>;

/**
 * The model's response schema carries Canvas source as nullable fields with
 * files as a { path, content } list, because strict output schemas can't
 * express a free-form map. Turn that into the stored shape: a path-to-content
 * map, with legacy screens' nulls dropped. Repeated paths are left as a list
 * so DesignScreenBatchSchema rejects them.
 */
export function canvasFilesAsRecords(result: unknown): unknown {
  if (!result || typeof result !== "object" || !Array.isArray((result as { screens?: unknown }).screens)) {
    return result;
  }
  const screens = (result as { screens: unknown[] }).screens.map((screen) => {
    if (!screen || typeof screen !== "object" || Array.isArray(screen)) return screen;
    const { sourceKind, entry, files, ...rest } = screen as Record<string, unknown>;
    const kept = {
      ...rest,
      ...(sourceKind != null ? { sourceKind } : {}),
      ...(entry != null ? { entry } : {}),
    };
    if (files == null) return kept;
    if (!Array.isArray(files)) return { ...kept, files };
    const record: Record<string, unknown> = {};
    for (const file of files) {
      const { path, content } = (file ?? {}) as { path?: unknown; content?: unknown };
      if (typeof path !== "string" || Object.hasOwn(record, path)) return { ...kept, files };
      record[path] = content;
    }
    return { ...kept, files: record };
  });
  return { ...(result as object), screens };
}
