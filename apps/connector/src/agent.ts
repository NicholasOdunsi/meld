import { CONNECTOR_VERSION } from "./version";
import { agentLog } from "./agent-log";
import { updateDrain, updateProbe, type DrainableEngine } from "./update-probe";
import { setTimeout as sleep } from "node:timers/promises";
import { arch as osArch, homedir, platform as osPlatform } from "node:os";
import { pathToFileURL } from "node:url";
import type { Provider, ProviderStatus } from "@meld/contracts";
import {
  nodeConnectorFileSystem,
  nodeManagedFileSystem,
  readConfig,
  type ConnectorFileSystem,
  type ManagedFileSystem,
} from "./config/connector-config";
import { connectorPaths, type ConnectorPaths } from "./config/paths";
import { EngineClient } from "./engine/engine-client";
import { EngineInstaller } from "./engine/engine-installer";
import { EngineProcess, nodeEngineSpawner, pickFreePort } from "./engine/engine-process";
import {
  nodeCommandRunner,
  type CommandRunner,
} from "./launchd/command-runner";
import type { CredentialStore } from "./pairing/credential-store";
import { KeychainStore } from "./pairing/keychain-store";
import { ProviderKeyStore } from "./pairing/provider-key-store";
import { ArtifactDownloader } from "./providers/artifact-downloader";
import { createClaudeAdapter } from "./providers/claude-adapter";
import { createCodexAdapter } from "./providers/codex-adapter";
import { createDeepSeekAdapter } from "./providers/deepseek-adapter";
import type { ProviderAdapter } from "./providers/provider-adapter";
import { ProviderDetector } from "./providers/provider-detector";
import { ProviderInstaller } from "./providers/provider-installer";
import {
  nodeProcessRunner,
  type ProcessRunner,
} from "./providers/process-runner";
import {
  launchAgentRuntimeActivator,
  nodeLoginScriptWriter,
  nodeSetupClock,
  ProviderSetup,
} from "./providers/provider-setup";
import { RuntimeInstaller } from "./providers/runtime-installer";
import { removeAbandonedWorkspaces } from "./security/task-workspace";
import { ensureSecurityShim } from "./security/security-shim";
import { BuildTaskRunner } from "./tasks/build-task";
import { TaskExecutor } from "./tasks/task-executor";
import {
  GatewayClient,
  type BuildTaskExecutorLike,
  type ProviderSetupLike,
  type TaskExecutorLike,
} from "./transport/gateway-client";

interface StartableGateway {
  start(): Promise<void>;
  stop?(): void | Promise<void>;
}

interface GatewayOptions {
  onConnected?(): void;
  updateRequested?(busy: boolean): boolean;
  diagnostic(line: string): void;
  gatewayUrl: string;
  credentialStore: CredentialStore;
  requestedProvider: Provider;
  createProviderSetup(): ProviderSetupLike;
  createTaskExecutor(): TaskExecutorLike;
  buildTaskExecutor?: BuildTaskExecutorLike;
  detectProviders(): Promise<ProviderStatus[]>;
  onTerminal(reason: string): void;
}

export interface AgentDependencies {
  paths: ConnectorPaths;
  runner: CommandRunner;
  fileSystem: ConnectorFileSystem;
  managedFileSystem?: ManagedFileSystem;
  processRunner?: ProcessRunner;
  platform?: string;
  arch?: string;
  fetch?: typeof globalThis.fetch;
  createCredentialStore?(
    runner: CommandRunner,
    deviceId: string,
  ): CredentialStore;
  createGatewayClient?(options: GatewayOptions): StartableGateway;
  sweepAbandonedWorkspaces?(paths: ConnectorPaths): Promise<unknown>;
  ensureSecurityShim?(paths: ConnectorPaths): Promise<void>;
  onConnected?(): void;
  createUpdateDrain?(engine: DrainableEngine): (busy: boolean) => boolean;
  diagnostic?(line: string): void;
}

function runtimeDependencies(): AgentDependencies {
  const paths = connectorPaths(homedir());
  const diagnostic = agentLog(paths.logFile);
  diagnostic(`startup ${CONNECTOR_VERSION}`);
  return {
    paths,
    diagnostic,
    onConnected: updateProbe(paths.bundleDir),
    createUpdateDrain: (engine) => updateDrain(paths.bundleDir, engine),
    runner: nodeCommandRunner,
    fileSystem: nodeConnectorFileSystem,
  };
}

/**
 * The shared provider graph the gateway client drives: one runtime installer,
 * provider installer, detector, setup, adapter registry, and task executor,
 * built from a single set of paths and process runner so every provider process
 * flows through the same choke point.
 */
function buildProviderGraph(dependencies: AgentDependencies): {
  createProviderSetup(): ProviderSetupLike;
  createTaskExecutor(): TaskExecutorLike;
  detectProviders(): Promise<ProviderStatus[]>;
} {
  const paths = dependencies.paths;
  const runner = dependencies.runner;
  const managedFileSystem =
    dependencies.managedFileSystem ?? nodeManagedFileSystem;
  const processRunner = dependencies.processRunner ?? nodeProcessRunner;
  const platform = dependencies.platform ?? osPlatform();
  const arch = dependencies.arch ?? osArch();
  const fetch = dependencies.fetch ?? globalThis.fetch;

  const runtimeInstaller = new RuntimeInstaller({
    paths,
    fileSystem: managedFileSystem,
    runner,
    downloader: new ArtifactDownloader({ fetch, fileSystem: managedFileSystem }),
    activator: launchAgentRuntimeActivator(paths, runner),
    platform,
    arch,
  });
  const providerInstaller = new ProviderInstaller({
    paths,
    fileSystem: managedFileSystem,
    runner,
    processRunner,
    platform,
  });
  const providerKeys = new ProviderKeyStore(dependencies.runner);
  const detector = new ProviderDetector({
    paths,
    fileSystem: managedFileSystem,
    processRunner,
    // A Keychain error throws, so the detector reports "unknown", not "signed out".
    hasOpenRouterKey: async () => (await providerKeys.read()) !== undefined,
  });
  const setup = new ProviderSetup({
    paths,
    fileSystem: managedFileSystem,
    runner,
    runtimeInstaller,
    providerInstaller,
    detector,
    scriptWriter: nodeLoginScriptWriter,
    clock: nodeSetupClock,
    platform,
  });
  const adapters: Partial<Record<Provider, ProviderAdapter>> = {
    codex: createCodexAdapter({ paths, processRunner }),
    claude: createClaudeAdapter({ paths, processRunner }),
    deepseek: createDeepSeekAdapter(),
  };
  const executor = new TaskExecutor({ paths, adapters });

  return {
    createProviderSetup: () => setup,
    createTaskExecutor: () => executor,
    detectProviders: () => detector.detectAll(),
  };
}

export async function startAgent(
  dependencies: AgentDependencies = runtimeDependencies(),
): Promise<StartableGateway> {
  const config = await readConfig(
    dependencies.paths,
    dependencies.fileSystem,
  );
  const credentialStore = dependencies.createCredentialStore
    ? dependencies.createCredentialStore(
        dependencies.runner,
        config.deviceId,
      )
    : new KeychainStore(dependencies.runner, config.deviceId);
  const diagnostic = dependencies.diagnostic ?? console.error;
  const graph = buildProviderGraph(dependencies);

  // Write the `security` shim before any provider can run, so the managed
  // Claude finds it first on PATH and never reaches for the login keychain.
  const ensureShim =
    dependencies.ensureSecurityShim ??
    ((paths: ConnectorPaths) => ensureSecurityShim(paths));
  await ensureShim(dependencies.paths);

  // Sweep workspaces a previous run left behind before opening the gateway, so
  // a stale task directory is never mistaken for a live one.
  const sweep =
    dependencies.sweepAbandonedWorkspaces ??
    ((paths: ConnectorPaths) => removeAbandonedWorkspaces(paths));
  await sweep(dependencies.paths);

  const paths = dependencies.paths;
  const fileSystem = dependencies.managedFileSystem ?? nodeManagedFileSystem;
  const fetch = dependencies.fetch ?? globalThis.fetch;
  const installer = new EngineInstaller({ paths, fileSystem, runner: dependencies.runner });
  const engine = new EngineProcess({
    paths, fileSystem, runner: dependencies.runner, spawner: nodeEngineSpawner(paths),
    pickPort: pickFreePort, fetch, sleep: (ms) => sleep(ms),
    keyStore: new ProviderKeyStore(dependencies.runner),
  });
  const client = new EngineClient({
    getHandle: async () => {
      if (!engine.current()) await installer.install();
      return engine.start();
    },
    refreshSession: (handle) => engine.refreshSession(handle),
    fetch,
  });
  const buildTaskExecutor = new BuildTaskRunner({ paths, fileSystem, runner: dependencies.runner,
    getEngine: async () => client, engineRunning: () => engine.current() !== null });
  const stopEngine = async () => {
    client.close();
    await engine.stop();
  };

  const gatewayOptions: GatewayOptions = {
    onConnected: dependencies.onConnected,
    // Stop only the process: the client reconnects if the update is abandoned.
    updateRequested: dependencies.createUpdateDrain?.({
      hasActiveBuild: () => buildTaskExecutor.hasActiveBuild(),
      stop: () => engine.stop(),
    }),
    diagnostic,
    gatewayUrl: config.gatewayUrl,
    credentialStore,
    requestedProvider: config.requestedProvider,
    createProviderSetup: graph.createProviderSetup,
    createTaskExecutor: graph.createTaskExecutor,
    buildTaskExecutor,
    detectProviders: graph.detectProviders,
    onTerminal(reason) {
      diagnostic(`Meld connector stopped: ${reason}.`);
      void stopEngine().catch(() => diagnostic("Could not stop the build engine."));
    },
  };
  const gateway = dependencies.createGatewayClient
    ? dependencies.createGatewayClient(gatewayOptions)
    : new GatewayClient(gatewayOptions);

  await gateway.start();
  return {
    start: () => gateway.start(),
    async stop() {
      await gateway.stop?.();
      await stopEngine();
    },
  };
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : "Unknown connector error.";
}

async function main(): Promise<void> {
  try {
    const gateway = await startAgent();
    const stop = () => {
      void Promise.resolve(gateway.stop?.()).catch(() => { process.exitCode = 1; });
    };
    process.once("SIGINT", stop);
    process.once("SIGTERM", stop);
  } catch (error) {
    console.error(`Meld connector failed: ${errorMessage(error)}`);
    process.exitCode = 1;
  }
}

const invokedPath = process.argv[1];
if (
  invokedPath !== undefined &&
  import.meta.url === pathToFileURL(invokedPath).href
) {
  void main();
}
