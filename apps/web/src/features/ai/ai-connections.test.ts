import { describe, expect, it } from "vitest";
import { mapAIConnections, type ListAIConnectionsRpcResult } from "./ai-connections";

const DEVICE_ID = "11111111-1111-4111-8111-111111111111";
const WORKSPACE_ID = "22222222-2222-4222-8222-222222222222";

function result(overrides: Partial<ListAIConnectionsRpcResult> = {}): ListAIConnectionsRpcResult {
  return {
    deviceId: DEVICE_ID,
    deviceName: "Max's Mac",
    preferredProvider: null,
    preferredModel: null,
    providers: [],
    ...overrides,
  };
}

describe("mapAIConnections", () => {
  it("reports all four build providers in BUILD_PROVIDERS order", () => {
    const mapped = mapAIConnections(result(), WORKSPACE_ID);
    expect(mapped.providers.map((provider) => provider.provider)).toEqual([
      "claude",
      "codex",
      "grok",
      "opencode",
    ]);
  });

  it("maps connected, signed-out, opencode signed-out, and missing rows", () => {
    const mapped = mapAIConnections(
      result({
        providers: [
          {
            provider: "claude",
            installation: "installed",
            version: "1.0.0",
            authentication: "authenticated",
            compatibility: "supported",
          },
          {
            provider: "grok",
            installation: "installed",
            version: "1.0.0",
            authentication: "signed_out",
            compatibility: "supported",
          },
          {
            provider: "opencode",
            installation: "installed",
            version: "1.0.0",
            authentication: "signed_out",
            compatibility: "supported",
          },
          // codex has no row at all.
        ],
      }),
      WORKSPACE_ID,
    );

    expect(mapped.providers).toEqual([
      expect.objectContaining({ provider: "claude", state: "connected", detail: null }),
      expect.objectContaining({ provider: "codex", state: "not_connected", detail: null }),
      expect.objectContaining({ provider: "grok", state: "needs_attention", detail: "Sign in again" }),
      expect.objectContaining({
        provider: "opencode",
        state: "needs_attention",
        detail: "Add your OpenRouter key",
      }),
    ]);
  });

  it("reports not_connected for an explicit not_installed row", () => {
    const mapped = mapAIConnections(
      result({
        providers: [
          {
            provider: "codex",
            installation: "not_installed",
            version: null,
            authentication: "unknown",
            compatibility: "unavailable",
          },
        ],
      }),
      WORKSPACE_ID,
    );
    expect(mapped.providers.find((provider) => provider.provider === "codex")).toMatchObject({
      state: "not_connected",
      detail: null,
    });
  });

  it("reports needs_attention with 'Update needed' for an outdated, authenticated connection", () => {
    const mapped = mapAIConnections(
      result({
        providers: [
          {
            provider: "claude",
            installation: "installed",
            version: "0.1.0",
            authentication: "authenticated",
            compatibility: "outdated",
          },
        ],
      }),
      WORKSPACE_ID,
    );
    expect(mapped.providers.find((provider) => provider.provider === "claude")).toMatchObject({
      state: "needs_attention",
      detail: "Update needed",
    });
  });

  it("carries models and defaultModel through", () => {
    const mapped = mapAIConnections(
      result({
        providers: [
          {
            provider: "opencode",
            installation: "installed",
            version: "1.0.0",
            authentication: "authenticated",
            compatibility: "supported",
            models: ["openrouter/qwen/qwen3-coder-next", "openrouter/moonshotai/kimi-k2.7-code"],
            defaultModel: "openrouter/qwen/qwen3-coder-next",
          },
        ],
      }),
      WORKSPACE_ID,
    );
    expect(mapped.providers.find((provider) => provider.provider === "opencode")).toMatchObject({
      models: ["openrouter/qwen/qwen3-coder-next", "openrouter/moonshotai/kimi-k2.7-code"],
      defaultModel: "openrouter/qwen/qwen3-coder-next",
    });
  });

  it("maps device and preferred provider/model", () => {
    const mapped = mapAIConnections(
      result({ preferredProvider: "grok", preferredModel: "grok-build" }),
      WORKSPACE_ID,
    );
    expect(mapped.device).toEqual({ id: DEVICE_ID, name: "Max's Mac" });
    expect(mapped.preferred).toEqual({ provider: "grok", model: "grok-build" });
  });

  it("maps a null device and null preferred to null, and sets devicesUrl", () => {
    const mapped = mapAIConnections(
      result({ deviceId: null, deviceName: null }),
      WORKSPACE_ID,
    );
    expect(mapped.device).toBeNull();
    expect(mapped.preferred).toBeNull();
    expect(mapped.devicesUrl).toBe(`/${WORKSPACE_ID}/settings/devices`);
  });
});
