"use server";

import { z } from "zod";
import { createClient } from "@/lib/supabase/server";

const Key = z.string().trim().min(1).max(200);
const Screen = z.object({
  key: Key,
  name: z.string().trim().min(1).max(120),
  role: z.enum(["main", "side"]),
  from: Key.nullable(),
  purpose: z.null(),
  samplePath: Key,
});
const Link = z.object({ from: Key, to: Key, label: z.string().trim().min(1).max(80) });
const Flow = z.object({
  name: z.string().trim().min(1).max(120),
  plan: z.object({ screens: z.array(Screen).min(1).max(12), links: z.array(Link).max(40) }),
}).superRefine((flow, context) => {
  const keys = new Set(flow.plan.screens.map((screen) => screen.key));
  const valid = keys.size === flow.plan.screens.length
    && flow.plan.screens.some((screen) => screen.role === "main")
    && flow.plan.screens.every((screen) =>
      screen.role === "main" ? screen.from === null : screen.from !== null && keys.has(screen.from))
    && flow.plan.links.every((link) => keys.has(link.from) && keys.has(link.to));
  if (!valid) context.addIssue({ code: "custom", message: "Invalid site flow." });
});
const Input = z.object({
  roomId: z.string().uuid(),
  starId: z.string().uuid(),
  flows: z.array(Flow).min(1).max(4),
});
const Saved = z.object({
  status: z.literal("saved"),
  flowIds: z.array(z.string().uuid()),
});

export type SaveSiteFlowsResult = { status: "saved" } | { status: "error" };

/** Replaces one Star's site flows with the map the Mac read from its code. */
export async function saveSiteFlows(input: unknown): Promise<SaveSiteFlowsResult> {
  const parsed = Input.safeParse(input);
  if (!parsed.success) return { status: "error" };
  try {
    const supabase = await createClient(new Headers());
    const { data, error } = await supabase.rpc("save_site_flows", {
      target_room_id: parsed.data.roomId,
      target_star_id: parsed.data.starId,
      target_flows: parsed.data.flows,
    });
    // The RPC returns {status:'saved', flowIds} or raises invalid_site_flows.
    if (error || !Saved.safeParse(data).success) return { status: "error" };
    return { status: "saved" };
  } catch {
    return { status: "error" };
  }
}
