import { describe, expect, it, vi } from "vitest";
import type { CommandResult, CommandRunner } from "../launchd/command-runner";
import { OPENROUTER_KEY_ACCOUNT, ProviderKeyStore } from "./provider-key-store";

const KEY = "sk-or-v1-abcdefghijklmnop";

function fake(result: CommandResult | Error = { stdout: "", code: 0 }) {
  const run = vi.fn<CommandRunner["run"]>(async () => {
    if (result instanceof Error) throw result;
    return result;
  });
  return { run, runner: { run } };
}

describe("ProviderKeyStore", () => {
  it("saves a well-formed key in the Keychain", async () => {
    const { run, runner } = fake();
    await new ProviderKeyStore(runner).save(KEY);
    expect(OPENROUTER_KEY_ACCOUNT).toBe("provider-key.openrouter");
    expect(run).toHaveBeenCalledExactlyOnceWith("/usr/bin/security", ["-i"], {
      stdin: `add-generic-password -U -s com.meld.agent -a provider-key.openrouter -w ${KEY}\n`,
    });
  });

  it("rejects a malformed key without calling the runner", async () => {
    const { run, runner } = fake();
    await expect(new ProviderKeyStore(runner).save("hello")).rejects.toThrow("That doesn't look like an OpenRouter key.");
    expect(run).not.toHaveBeenCalled();
  });

  it("reads the trimmed key, or undefined when none is stored", async () => {
    expect(await new ProviderKeyStore(fake({ stdout: `${KEY}\n`, code: 0 }).runner).read()).toBe(KEY);
    expect(await new ProviderKeyStore(fake({ stdout: "\n", code: 0 }).runner).read()).toBeUndefined();
    const missing = fake({ stdout: "", code: 44 });
    expect(await new ProviderKeyStore(missing.runner).read()).toBeUndefined();
    expect(missing.run).toHaveBeenCalledWith("/usr/bin/security", [
      "find-generic-password", "-s", "com.meld.agent", "-a", "provider-key.openrouter", "-w",
    ]);
  });

  it("throws on any other exit code, never quoting the key", async () => {
    const store = new ProviderKeyStore(fake({ stdout: KEY, stderr: KEY, code: 51 }).runner);
    await expect(store.read()).rejects.toThrow(/exit code 51/);
    await expect(store.read()).rejects.not.toThrow(KEY);
    const save = new ProviderKeyStore(fake({ stdout: "", stderr: KEY, code: 1 }).runner);
    await expect(save.save(KEY)).rejects.toSatisfy((error: Error) => !error.message.includes(KEY));
    const thrown = new ProviderKeyStore(fake(new Error(`boom ${KEY}`)).runner);
    await expect(thrown.read()).rejects.toSatisfy((error: Error) => !error.message.includes(KEY));
  });

  it("clears the key and tolerates a missing item", async () => {
    const { run, runner } = fake({ stdout: "", code: 44 });
    await new ProviderKeyStore(runner).clear();
    expect(run).toHaveBeenCalledWith("/usr/bin/security", [
      "delete-generic-password", "-s", "com.meld.agent", "-a", "provider-key.openrouter",
    ]);
    await expect(new ProviderKeyStore(fake({ stdout: "", code: 1 }).runner).clear()).rejects.toThrow(/exit code 1/);
  });
});
