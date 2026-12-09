import type { BuildProvider, ProviderStatus } from "@meld/contracts";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { DeviceSummary } from "@/features/ai/device-service";

const mocks = vi.hoisted(() => ({
  createClient: vi.fn(),
  listDevices: vi.fn(),
  rpc: vi.fn(),
  preference: vi.fn(),
}));

vi.mock("@/lib/supabase/server", () => ({ createClient: mocks.createClient }));
vi.mock("@/features/ai/device-service", () => ({ listDevices: mocks.listDevices }));

import { enqueueCodeLink } from "./build-actions";

const macId = "30000000-0000-4000-8000-000000000003";
const secondMacId = "40000000-0000-4000-8000-000000000004";
const taskId = "20000000-0000-4000-8000-000000000002";
const input = {
  roomId: "10000000-0000-4000-8000-000000000001",
  target: { kind: "github", repository: "owner/repo" },
};

function device(id: string, provider: ProviderStatus["provider"], lastSeenAt = "2026-11-30T12:00:00.000Z"): DeviceSummary {
  return {
    id,
    name: "Mac",
    platform: "darwin",
    status: "active",
    connectorVersion: null,
    createdAt: lastSeenAt,
    lastSeenAt,
    providers: [{
      provider,
      installation: "installed",
      authentication: "authenticated",
      compatibility: "supported",
      version: "1.0.0",
      lastSeenAt,
    }],
  };
}

describe("enqueueCodeLink", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    mocks.createClient.mockResolvedValue({
      rpc: mocks.rpc,
      from: () => ({ select: () => ({ maybeSingle: mocks.preference }) }),
    });
    mocks.rpc.mockResolvedValue({ data: taskId, error: null });
    mocks.preference.mockResolvedValue({ data: null, error: null });
  });

  it.each<BuildProvider>(["grok", "opencode"])(
    "links a repository when %s is the only connected provider",
    async (provider) => {
      mocks.listDevices.mockResolvedValue([device(macId, provider)]);

      await expect(enqueueCodeLink(input)).resolves.toBe(taskId);
      expect(mocks.rpc).toHaveBeenCalledExactlyOnceWith("queue_build_task", {
        target_room_id: input.roomId,
        target_kind: "code_link",
        target_provider: provider,
        target_device_id: macId,
        target_link: input.target,
      });
    },
  );

  it("keeps the saved default Mac when it has a ready coding provider", async () => {
    mocks.listDevices.mockResolvedValue([
      device(macId, "grok"),
      device(secondMacId, "codex", "2026-11-30T13:00:00.000Z"),
    ]);
    mocks.preference.mockResolvedValue({
      data: { default_device_id: macId, default_provider: "deepseek" },
      error: null,
    });

    await enqueueCodeLink(input);
    expect(mocks.rpc).toHaveBeenCalledWith("queue_build_task", expect.objectContaining({
      target_device_id: macId,
      target_provider: "grok",
    }));
  });

  it("honors an explicit Mac even if another device has the requested provider", async () => {
    mocks.listDevices.mockResolvedValue([device(macId, "codex"), device(secondMacId, "grok")]);

    await expect(enqueueCodeLink({ ...input, deviceId: macId, provider: "grok" })).rejects.toThrow("Grok isn't connected");
    expect(mocks.preference).not.toHaveBeenCalled();
    expect(mocks.rpc).not.toHaveBeenCalled();
  });
});
