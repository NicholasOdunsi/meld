import {
  BUILD_PROVIDERS,
  PROVIDER_DISPLAY_NAME,
  ProviderStatusSchema,
  type AIConnectionsResponse,
  type AIConnectionView,
  type BuildProvider,
  type ProviderStatus,
} from "@meld/contracts";
import { z } from "zod";

// Shape returned by the list_ai_connections RPC (Task 2 migration
// 20261130120000_grok_opencode_providers.sql): the most-recently-active
// device plus its provider connection rows, or all-null when the caller has
// no active device.
export const ListAIConnectionsRpcSchema = z.object({
  deviceId: z.string().uuid().nullable(),
  deviceName: z.string().nullable(),
  preferredProvider: z.string().nullable(),
  preferredModel: z.string().nullable(),
  providers: z.array(ProviderStatusSchema),
});
export type ListAIConnectionsRpcResult = z.infer<typeof ListAIConnectionsRpcSchema>;

function asBuildProvider(value: string | null): BuildProvider | null {
  return value !== null && (BUILD_PROVIDERS as readonly string[]).includes(value)
    ? (value as BuildProvider)
    : null;
}

// connected  = installed + authenticated + supported.
// not_connected = no row at all, or the connector reports not_installed.
// needs_attention = anything else, with a detail naming the fix: a signed-out
// OpenCode connection names its OpenRouter key specifically (there is no
// "sign in" step to send the user back to); every other signed-out
// connection says "Sign in again"; anything else (outdated/unavailable
// compatibility, or an installation still in progress or failed) says
// "Update needed".
function connectionState(
  provider: BuildProvider,
  status: ProviderStatus | undefined,
): { state: AIConnectionView["state"]; detail: string | null } {
  if (!status || status.installation === "not_installed") {
    return { state: "not_connected", detail: null };
  }
  if (
    status.installation === "installed" &&
    status.authentication === "authenticated" &&
    status.compatibility === "supported"
  ) {
    return { state: "connected", detail: null };
  }
  if (status.authentication === "signed_out") {
    return {
      state: "needs_attention",
      detail: provider === "opencode" ? "Add your OpenRouter key" : "Sign in again",
    };
  }
  return { state: "needs_attention", detail: "Update needed" };
}

// Pure mapper from the RPC's raw connection rows to the shape the Mac app's
// shelf API serves. Always reports all four build providers, in
// BUILD_PROVIDERS order, regardless of which ones have a connection row.
export function mapAIConnections(
  result: ListAIConnectionsRpcResult,
  workspaceId: string,
): AIConnectionsResponse {
  const byProvider = new Map<BuildProvider, ProviderStatus>();
  for (const status of result.providers) {
    const provider = asBuildProvider(status.provider);
    if (provider) byProvider.set(provider, status);
  }

  const providers: AIConnectionView[] = BUILD_PROVIDERS.map((provider) => {
    const status = byProvider.get(provider);
    const { state, detail } = connectionState(provider, status);
    return {
      provider,
      label: PROVIDER_DISPLAY_NAME[provider],
      state,
      detail,
      models: status?.models ?? [],
      defaultModel: status?.defaultModel ?? null,
    };
  });

  const preferredProvider = asBuildProvider(result.preferredProvider);

  return {
    device:
      result.deviceId !== null && result.deviceName !== null
        ? { id: result.deviceId, name: result.deviceName }
        : null,
    preferred: preferredProvider ? { provider: preferredProvider, model: result.preferredModel } : null,
    providers,
    devicesUrl: `/${workspaceId}/settings/devices`,
  };
}
