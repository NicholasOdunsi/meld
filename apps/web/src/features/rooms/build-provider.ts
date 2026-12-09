import {
  BUILD_PROVIDERS,
  PROVIDER_DISPLAY_NAME,
  isBuildProvider,
  type BuildProvider,
  type ProviderStatus,
} from "@meld/contracts";

export function readyBuildProviders(providers: ProviderStatus[]): BuildProvider[] {
  const ready = new Set<BuildProvider>();
  for (const status of providers) {
    if (
      isBuildProvider(status.provider) &&
      status.installation === "installed" &&
      status.authentication === "authenticated" &&
      status.compatibility === "supported"
    ) {
      ready.add(status.provider);
    }
  }
  return BUILD_PROVIDERS.filter((provider) => ready.has(provider));
}

// Pure choice of which coding AI runs a build: an explicit request wins (and
// must be ready), then the Mac's saved preference, then the first ready
// provider in BUILD_PROVIDERS order. DeepSeek is content-only and never builds.
export function pickBuildProvider(
  providers: ProviderStatus[],
  requested: BuildProvider | null | undefined,
  preferred: BuildProvider | null,
): BuildProvider {
  const ready = readyBuildProviders(providers);
  if (requested) {
    if (ready.includes(requested)) return requested;
    throw new Error(
      `${PROVIDER_DISPLAY_NAME[requested]} isn't connected on the linked Mac. Connect it in Settings → AI connections.`,
    );
  }
  if (preferred && ready.includes(preferred)) return preferred;
  const first = ready[0];
  if (!first) {
    throw new Error("Connect a coding AI (Claude Code, Codex, Grok or Open-source models) on the linked Mac to build.");
  }
  return first;
}
