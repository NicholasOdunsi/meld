import type { ProviderStatus } from "@meld/contracts";
import { describe, expect, it } from "vitest";
import { pickBuildProvider } from "./build-provider";

function status(provider: ProviderStatus["provider"], ready = true): ProviderStatus {
  return {
    provider,
    installation: ready ? "installed" : "not_installed",
    authentication: ready ? "authenticated" : "unauthenticated",
    compatibility: "supported",
    version: "1.0.0",
  } as ProviderStatus;
}

describe("pickBuildProvider", () => {
  it("uses the requested provider when it is ready", () => {
    expect(pickBuildProvider([status("claude"), status("grok")], "grok", "claude")).toBe("grok");
  });

  it("throws with the display name when the requested provider is not ready", () => {
    expect(() => pickBuildProvider([status("claude"), status("grok", false)], "grok", null)).toThrow(
      "Grok isn't connected on the linked Mac. Connect it in Settings → AI connections.",
    );
  });

  it("uses the preferred provider when nothing is requested", () => {
    expect(pickBuildProvider([status("claude"), status("opencode")], null, "opencode")).toBe("opencode");
  });

  it("falls back to the first ready provider in BUILD_PROVIDERS order", () => {
    expect(pickBuildProvider([status("opencode"), status("codex"), status("grok", false)], undefined, "grok")).toBe("codex");
  });

  it("throws when nothing is ready", () => {
    expect(() => pickBuildProvider([status("claude", false)], null, null)).toThrow(
      "Connect a coding AI (Claude Code, Codex, Grok or Open-source models) on the linked Mac to build.",
    );
  });

  it("ignores deepseek", () => {
    expect(() => pickBuildProvider([status("deepseek")], null, null)).toThrow(/Connect a coding AI/);
  });
});
