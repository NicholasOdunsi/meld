import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { describe, expect, it, vi } from "vitest";
import type { ConnectorFileSystem } from "./config/connector-config";
import { connectorPaths } from "./config/paths";
import type { CommandRunner } from "./launchd/command-runner";
import type { CredentialStore } from "./pairing/credential-store";
import { startAgent, type AgentDependencies } from "./agent";
import { updateDrain } from "./update-probe";

const paths = connectorPaths("/Users/ada");
const config = {
  gatewayUrl: "ws://127.0.0.1:8787/ws",
  deviceId: "00000000-0000-4000-8000-000000000123",
  requestedProvider: "claude",
};

function configuredFileSystem(events: string[]): ConnectorFileSystem {
  return {
    exists: vi.fn(async (file) => {
      events.push(`exists:${file}`);
      return file === paths.configFile;
    }),
    readText: vi.fn(async () => {
      events.push("read config");
      return JSON.stringify(config);
    }),
    writePrivateText: vi.fn(),
    copyFile: vi.fn(),
    makeDirectory: vi.fn(),
    removeTree: vi.fn(),
  };
}

describe("background agent", () => {
  it("binds the credential and selected provider after reading config", async () => {
    const events: string[] = [];
    const runner: CommandRunner = {
      run: vi.fn(),
    };
    const credentialStore: CredentialStore = {
      save: vi.fn(),
      read: vi.fn(),
      delete: vi.fn(),
      probe: vi.fn(),
    };
    const start = vi.fn(async () => {
      events.push("start gateway");
    });
    const createCredentialStore = vi.fn(
      (_runner: CommandRunner, deviceId: string) => {
        events.push(`bind store:${deviceId}`);
        return credentialStore;
      },
    );
    const createGatewayClient = vi.fn(
      (options: { gatewayUrl: string }) => {
        events.push(`create gateway:${options.gatewayUrl}`);
        return { start };
      },
    );
    const sweepAbandonedWorkspaces = vi.fn(async () => {
      events.push("sweep workspaces");
      return [];
    });

    await startAgent({
      paths,
      runner,
      fileSystem: configuredFileSystem(events),
      createCredentialStore,
      createGatewayClient,
      sweepAbandonedWorkspaces,
      ensureSecurityShim: () => Promise.resolve(),
    });

    expect(createCredentialStore).toHaveBeenCalledWith(
      runner,
      config.deviceId,
    );
    expect(sweepAbandonedWorkspaces).toHaveBeenCalledWith(paths);
    expect(createGatewayClient).toHaveBeenCalledWith({
      diagnostic: expect.any(Function),
      gatewayUrl: config.gatewayUrl,
      credentialStore,
      requestedProvider: "claude",
      createProviderSetup: expect.any(Function),
      createTaskExecutor: expect.any(Function),
      buildTaskExecutor: expect.objectContaining({ execute: expect.any(Function) }),
      detectProviders: expect.any(Function),
      onTerminal: expect.any(Function),
    });
    expect(events).toEqual([
      `exists:${paths.configFile}`,
      "read config",
      `bind store:${config.deviceId}`,
      "sweep workspaces",
      `create gateway:${config.gatewayUrl}`,
      "start gateway",
    ]);
  });

  it("lets an update check and stop the build engine without starting it", async () => {
    const run = vi.fn();
    const updateRequested = vi.fn(() => false);
    const createUpdateDrain = vi.fn<NonNullable<AgentDependencies["createUpdateDrain"]>>(() => updateRequested);
    const createGatewayClient = vi.fn<NonNullable<AgentDependencies["createGatewayClient"]>>(() => ({ start: vi.fn() }));
    await startAgent({
      paths,
      runner: { run },
      fileSystem: configuredFileSystem([]),
      createUpdateDrain,
      createGatewayClient,
      sweepAbandonedWorkspaces: async () => [],
      ensureSecurityShim: () => Promise.resolve(),
    });
    expect(createGatewayClient.mock.calls[0]![0].updateRequested).toBe(updateRequested);
    const engine = createUpdateDrain.mock.calls[0]![0];
    await expect(engine.hasActiveBuild()).resolves.toBe(false);
    await engine.stop();
    expect(run).not.toHaveBeenCalled();
  });

  it("answers idle after a build whose engine never started, without launching it", async () => {
    const root = mkdtempSync(path.join(tmpdir(), "meld-agent-"));
    try {
      const id = "10000000-0000-4000-8000-000000000001";
      const files = new Map([[path.join(paths.engineRoot, "projects", `${id}.json`), JSON.stringify({ root: "/repo", baseRef: "main" })]]);
      const run = vi.fn<CommandRunner["run"]>(async (command) => {
        if (command === "/usr/bin/git") return { code: 0, stdout: "main" };
        throw new Error("npm is unavailable");
      });
      const launches = () => run.mock.calls.filter(([command]) => command === paths.runtimeNpm).length;
      const createGatewayClient = vi.fn<NonNullable<AgentDependencies["createGatewayClient"]>>(() => ({ start: vi.fn() }));
      await startAgent({
        paths,
        runner: { run },
        fileSystem: configuredFileSystem([]),
        managedFileSystem: {
          exists: async (file) => files.has(file),
          readText: async (file) => files.get(file)!,
          writePrivateText: async (file, value) => { files.set(file, value); },
          rename: async (from, to) => { files.set(to, files.get(from)!); files.delete(from); },
          removeTree: async (file) => { files.delete(file); },
          makeDirectory: vi.fn(),
          copyFile: vi.fn(),
          createSymlink: vi.fn(),
          readSymlink: vi.fn(),
          openPrivateFile: vi.fn(),
        },
        createUpdateDrain: (engine) => updateDrain(root, engine),
        createGatewayClient,
        sweepAbandonedWorkspaces: async () => [],
        ensureSecurityShim: () => Promise.resolve(),
      });
      const options = createGatewayClient.mock.calls[0]![0];
      await expect(options.buildTaskExecutor!.execute({
        taskId: id, attemptId: "attempt", provider: "claude",
        context: {
          kind: "build_turn", projectId: id, engineProjectId: id, starTaskId: id, sourceMessageId: id, text: "Add a line",
        },
      }, new AbortController().signal, vi.fn())).rejects.toThrow();
      expect(launches()).toBe(1);

      writeFileSync(path.join(root, "update-drain"), `${process.pid}:update`);
      await vi.waitFor(() => {
        options.updateRequested!(false);
        expect(readFileSync(path.join(root, "update-state"), "utf8")).toMatch(/:idle$/);
      });
      expect(launches()).toBe(1);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  it("emits an actionable diagnostic for terminal authentication", async () => {
    const diagnostics: string[] = [];
    let terminal: ((reason: string) => void) | undefined;

    await startAgent({
      paths,
      runner: { run: vi.fn() },
      fileSystem: configuredFileSystem([]),
      createCredentialStore: () => ({
        save: vi.fn(),
        read: vi.fn(),
        delete: vi.fn(),
        probe: vi.fn(),
      }),
      createGatewayClient: (options) => {
        terminal = options.onTerminal;
        return { start: vi.fn() };
      },
      sweepAbandonedWorkspaces: async () => [],
      ensureSecurityShim: () => Promise.resolve(),
      diagnostic: (line) => diagnostics.push(line),
    });

    terminal?.("re-pair required");

    expect(diagnostics).toEqual([
      "Meld connector stopped: re-pair required.",
    ]);
  });
});
