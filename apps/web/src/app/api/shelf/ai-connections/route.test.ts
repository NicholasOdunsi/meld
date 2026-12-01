import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  createShelfServerClient: vi.fn(),
  authenticateShelfRequest: vi.fn(),
  rpc: vi.fn(),
}));
vi.mock("@/lib/supabase/shelf-server", () => ({ createShelfServerClient: mocks.createShelfServerClient }));
vi.mock("@/features/inspiration/shelf-auth", () => ({ authenticateShelfRequest: mocks.authenticateShelfRequest }));

import { GET, PATCH } from "./route";

const PRINCIPAL = {
  tokenId: "11111111-1111-4111-8111-111111111111",
  userId: "22222222-2222-4222-8222-222222222222",
  workspaceId: "33333333-3333-4333-8333-333333333333",
};
const DEVICE_ID = "44444444-4444-4444-8444-444444444444";

function connectionsRpcResult(overrides: Record<string, unknown> = {}) {
  return {
    deviceId: DEVICE_ID,
    deviceName: "Max's Mac",
    preferredProvider: null,
    preferredModel: null,
    providers: [],
    ...overrides,
  };
}

function patchRequest(body: unknown) {
  return new Request("http://localhost/api/shelf/ai-connections", {
    method: "PATCH",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
}

describe("/api/shelf/ai-connections", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.createShelfServerClient.mockReturnValue({ rpc: mocks.rpc });
  });

  describe("GET", () => {
    it("401s without a valid token", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(null);
      const response = await GET(new Request("http://localhost/api/shelf/ai-connections"));
      expect(response.status).toBe(401);
      expect(await response.json()).toEqual({
        error: { code: "unauthorized", message: expect.any(String) },
      });
    });

    it("maps claude connected, grok signed_out, opencode signed_out, and codex missing", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      mocks.rpc.mockResolvedValue({
        data: connectionsRpcResult({
          providers: [
            { provider: "claude", installation: "installed", version: "1.0.0", authentication: "authenticated", compatibility: "supported" },
            { provider: "grok", installation: "installed", version: "1.0.0", authentication: "signed_out", compatibility: "supported" },
            { provider: "opencode", installation: "installed", version: "1.0.0", authentication: "signed_out", compatibility: "supported" },
          ],
        }),
        error: null,
      });

      const response = await GET(new Request("http://localhost/api/shelf/ai-connections"));
      expect(mocks.rpc).toHaveBeenCalledWith("list_ai_connections", { actor_user_id: PRINCIPAL.userId });
      expect(response.status).toBe(200);
      const body = await response.json();
      expect(body.device).toEqual({ id: DEVICE_ID, name: "Max's Mac" });
      expect(body.devicesUrl).toBe(`/${PRINCIPAL.workspaceId}/settings/devices`);
      expect(body.providers).toEqual([
        expect.objectContaining({ provider: "claude", state: "connected" }),
        expect.objectContaining({ provider: "codex", state: "not_connected" }),
        expect.objectContaining({ provider: "grok", state: "needs_attention", detail: "Sign in again" }),
        expect.objectContaining({ provider: "opencode", state: "needs_attention", detail: "Add your OpenRouter key" }),
      ]);
    });

    it("503s when the connections query fails", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      mocks.rpc.mockResolvedValue({ data: null, error: { message: "boom" } });
      const response = await GET(new Request("http://localhost/api/shelf/ai-connections"));
      expect(response.status).toBe(503);
    });
  });

  describe("PATCH", () => {
    it("401s without a valid token", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(null);
      const response = await PATCH(patchRequest({ provider: "grok", model: "grok-build" }));
      expect(response.status).toBe(401);
    });

    it("calls set_build_preference with actor_user_id = principal", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      mocks.rpc.mockResolvedValue({ data: null, error: null });
      const response = await PATCH(patchRequest({ provider: "grok", model: "grok-build" }));
      expect(mocks.rpc).toHaveBeenCalledWith("set_build_preference", {
        actor_user_id: PRINCIPAL.userId,
        target_provider: "grok",
        target_model: "grok-build",
      });
      expect(response.status).toBe(204);
    });

    it("accepts a null provider and null model to clear the preference", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      mocks.rpc.mockResolvedValue({ data: null, error: null });
      const response = await PATCH(patchRequest({ provider: null, model: null }));
      expect(mocks.rpc).toHaveBeenCalledWith("set_build_preference", {
        actor_user_id: PRINCIPAL.userId,
        target_provider: null,
        target_model: null,
      });
      expect(response.status).toBe(204);
    });

    it("400s for a content-only provider", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      const response = await PATCH(patchRequest({ provider: "deepseek", model: null }));
      expect(response.status).toBe(400);
      expect(mocks.rpc).not.toHaveBeenCalled();
    });

    it("400s for malformed JSON", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      const response = await PATCH(
        new Request("http://localhost/api/shelf/ai-connections", { method: "PATCH", body: "not json" }),
      );
      expect(response.status).toBe(400);
    });

    it("409s with 'Connect your Mac first.' when the RPC reports no_active_device", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      mocks.rpc.mockResolvedValue({ data: null, error: { message: "no_active_device" } });
      const response = await PATCH(patchRequest({ provider: "grok", model: "grok-build" }));
      expect(response.status).toBe(409);
      expect(await response.json()).toEqual({ error: "Connect your Mac first." });
    });

    it("503s on an unrelated RPC failure", async () => {
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      mocks.rpc.mockResolvedValue({ data: null, error: { message: "boom" } });
      const response = await PATCH(patchRequest({ provider: "grok", model: "grok-build" }));
      expect(response.status).toBe(503);
    });
  });

  describe("fake mode (MELD_E2E_FAKE_*)", () => {
    const env = process.env;

    beforeEach(async () => {
      process.env = { ...env, MELD_E2E_FAKE_DISCOVERY: "true", MELD_E2E_FAKE_WORKSPACES: "true", NODE_ENV: "test" };
      mocks.authenticateShelfRequest.mockResolvedValue(PRINCIPAL);
      const { resetAIConnectionsFake } = await import("@/features/inspiration/inspiration-fake");
      resetAIConnectionsFake();
    });

    afterEach(() => {
      process.env = env;
    });

    it("serves fixture data and lets PATCH roundtrip through GET, without touching the RPC", async () => {
      const before = await GET(new Request("http://localhost/api/shelf/ai-connections"));
      expect(before.status).toBe(200);
      const beforeBody = await before.json();
      expect(beforeBody.preferred).toBeNull();
      expect(beforeBody.providers).toHaveLength(4);
      expect(mocks.rpc).not.toHaveBeenCalled();

      const patchResponse = await PATCH(patchRequest({ provider: "grok", model: "grok-build" }));
      expect(patchResponse.status).toBe(204);
      expect(mocks.rpc).not.toHaveBeenCalled();

      const after = await GET(new Request("http://localhost/api/shelf/ai-connections"));
      expect((await after.json()).preferred).toEqual({ provider: "grok", model: "grok-build" });
    });
  });
});
