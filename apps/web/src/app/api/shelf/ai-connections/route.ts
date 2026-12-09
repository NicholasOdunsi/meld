import { BuildPreferenceRequestSchema } from "@meld/contracts";
import { authenticateShelfRequest } from "@/features/inspiration/shelf-auth";
import { shelfError } from "@/features/inspiration/shelf-responses";
import { ListAIConnectionsRpcSchema, mapAIConnections } from "@/features/ai/ai-connections";
import { isRoomFakeEnabled } from "@/features/rooms/e2e-gate";
import { createShelfServerClient } from "@/lib/supabase/shelf-server";

function rpcErrorMessage(error: unknown): string {
  return typeof error === "object" && error !== null && "message" in error && typeof error.message === "string"
    ? error.message
    : "";
}

function connectShelfServerClient(): ReturnType<typeof createShelfServerClient> | null {
  try {
    return createShelfServerClient();
  } catch {
    if (isRoomFakeEnabled()) return {} as ReturnType<typeof createShelfServerClient>;
    console.error("Shelf server configuration error");
    return null;
  }
}

export async function GET(request: Request) {
  const supabase = connectShelfServerClient();
  if (!supabase) return shelfError("unavailable");

  const principal = await authenticateShelfRequest(request, supabase);
  if (!principal) return shelfError("unauthorized");

  if (isRoomFakeEnabled()) {
    const { fakeListAIConnections } = await import("@/features/inspiration/inspiration-fake");
    return Response.json(mapAIConnections(fakeListAIConnections(), principal.workspaceId));
  }

  const { data, error } = await supabase.rpc("list_ai_connections", {
    actor_user_id: principal.userId,
  });
  const parsed = ListAIConnectionsRpcSchema.safeParse(data);
  if (error || !parsed.success) {
    console.error("list_ai_connections failed");
    return shelfError("unavailable");
  }

  return Response.json(mapAIConnections(parsed.data, principal.workspaceId));
}

export async function PATCH(request: Request) {
  const supabase = connectShelfServerClient();
  if (!supabase) return shelfError("unavailable");

  const principal = await authenticateShelfRequest(request, supabase);
  if (!principal) return shelfError("unauthorized");

  let json: unknown;
  try {
    json = await request.json();
  } catch {
    return Response.json({ error: "Invalid request." }, { status: 400 });
  }
  const parsed = BuildPreferenceRequestSchema.safeParse(json);
  if (!parsed.success) {
    return Response.json({ error: "Invalid request." }, { status: 400 });
  }

  if (isRoomFakeEnabled()) {
    const { fakeSetBuildPreference } = await import("@/features/inspiration/inspiration-fake");
    fakeSetBuildPreference(parsed.data.provider, parsed.data.model);
    return new Response(null, { status: 204 });
  }

  const { data: _data, error } = await supabase.rpc("set_build_preference", {
    actor_user_id: principal.userId,
    target_provider: parsed.data.provider,
    target_model: parsed.data.model,
  });

  if (error) {
    if (rpcErrorMessage(error).includes("no_active_device")) {
      return Response.json({ error: "Connect your Mac first." }, { status: 409 });
    }
    console.error("set_build_preference failed");
    return shelfError("unavailable");
  }

  return new Response(null, { status: 204 });
}
