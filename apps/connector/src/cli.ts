import { bundleStamp } from "./version";
import { homedir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import type { ProviderStatus } from "@meld/contracts";
import {
  ConnectorConfigError,
  nodeConnectorFileSystem,
  nodeManagedFileSystem,
  readConfig,
  writeConfig,
  type ConnectorFileSystem,
} from "./config/connector-config";
import { connectorPaths, type ConnectorPaths } from "./config/paths";
import { startAgent } from "./agent";
import { nodeProcessRunner } from "./providers/process-runner";
import { ProviderDetector } from "./providers/provider-detector";
import {
  installLaunchAgent,
  isLaunchAgentLoaded,
  launchAgentRunState,
  uninstallLaunchAgent,
  type AgentRunState,
} from "./launchd/launch-agent";
import {
  nodeCommandRunner,
  type CommandRunner,
} from "./launchd/command-runner";
import type { CredentialStore } from "./pairing/credential-store";
import { KeychainStore } from "./pairing/keychain-store";
import { ProviderKeyStore } from "./pairing/provider-key-store";
import {
  PairingClient,
  type PairingResult,
} from "./pairing/pairing-client";

const BUILD_COMMAND = "pnpm --filter @meld/connector build";
const DEFAULT_APP_URL = "http://127.0.0.1:3000";
const DEFAULT_GATEWAY_URL = "ws://127.0.0.1:8787/ws";
const STATUS_LOG_LINES = 20;
// Long enough for a connector with a rejected credential to reach its terminal
// "re-pair required" exit before `pair` reports whether it is actually running.
const CONNECTOR_SETTLE_MS = 1500;

interface PairingClientLike {
  pair(code: string): Promise<PairingResult>;
}

export interface LaunchAgentOperations {
  install(
    paths: ConnectorPaths,
    nodePath: string,
    runner: CommandRunner,
  ): Promise<void>;
  uninstall(
    paths: ConnectorPaths,
    runner: CommandRunner,
  ): Promise<void>;
  isLoaded(
    paths: ConnectorPaths,
    runner: CommandRunner,
  ): Promise<boolean>;
  runState(
    paths: ConnectorPaths,
    runner: CommandRunner,
  ): Promise<AgentRunState>;
}

export interface CliDependencies {
  paths: ConnectorPaths;
  builtAgentEntry: string;
  gatewayUrl: string;
  nodePath: string;
  runner: CommandRunner;
  fileSystem: ConnectorFileSystem;
  createCredentialStore(deviceId?: string): CredentialStore;
  createPairingClient(
    credentialStore: CredentialStore,
  ): PairingClientLike;
  launchAgent: LaunchAgentOperations;
  startForeground(): Promise<void>;
  /**
   * Pause after installing the LaunchAgent so a connector that will exit
   * "re-pair required" has time to do so before we report its state.
   */
  waitForConnectorSettle(): Promise<void>;
  detectProviders(): Promise<ProviderStatus[]>;
  output(line: string): void;
  readStdin(): Promise<string>;
  keyStore: Pick<ProviderKeyStore, "save" | "clear">;
  /** Restarts the installed LaunchAgent so it picks up a changed provider key. */
  restartAgent(): Promise<void>;
}

function runtimeDependencies(): CliDependencies {
  const paths = connectorPaths(homedir());
  const runner = nodeCommandRunner;
  const fileSystem = nodeConnectorFileSystem;
  const appUrl = process.env.MELD_APP_URL ?? DEFAULT_APP_URL;
  const gatewayUrl =
    process.env.MELD_GATEWAY_URL ?? DEFAULT_GATEWAY_URL;

  return {
    paths,
    builtAgentEntry: fileURLToPath(
      new URL("../dist/agent.mjs", import.meta.url),
    ),
    gatewayUrl,
    nodePath: process.execPath,
    runner,
    fileSystem,
    createCredentialStore: (deviceId) =>
      new KeychainStore(runner, deviceId),
    createPairingClient: (credentialStore) =>
      new PairingClient({
        baseUrl: appUrl,
        credentialStore,
        fetch: globalThis.fetch,
      }),
    launchAgent: {
      install: installLaunchAgent,
      uninstall: uninstallLaunchAgent,
      isLoaded: isLaunchAgentLoaded,
      runState: launchAgentRunState,
    },
    startForeground: async () => {
      await startAgent({ paths, runner, fileSystem });
    },
    waitForConnectorSettle: () =>
      new Promise((resolve) => setTimeout(resolve, CONNECTOR_SETTLE_MS)),
    detectProviders: () =>
      new ProviderDetector({
        paths,
        fileSystem: nodeManagedFileSystem,
        processRunner: nodeProcessRunner,
        // A Keychain error throws, so the detector reports "unknown", not "signed out".
        hasOpenRouterKey: async () => (await new ProviderKeyStore(runner).read()) !== undefined,
      }).detectAll(),
    output: console.log,
    readStdin: async () => {
      const chunks: Buffer[] = [];
      for await (const chunk of process.stdin) chunks.push(Buffer.from(chunk));
      return Buffer.concat(chunks).toString("utf8");
    },
    keyStore: new ProviderKeyStore(runner),
    restartAgent: async () => {
      const uid = process.getuid?.();
      if (uid === undefined) return;
      await runner.run("/bin/launchctl", ["kickstart", "-k", `gui/${uid}/${paths.launchLabel}`]).catch(() => undefined);
    },
  };
}

function pairingCode(argv: string[]): string {
  if (argv.length !== 3 || argv[1] !== "--join" || !argv[2]) {
    throw new Error("Usage: cli pair --join <code>");
  }
  return argv[2];
}

async function pair(
  argv: string[],
  dependencies: CliDependencies,
): Promise<void> {
  const code = pairingCode(argv);
  const builtCliEntry = path.join(path.dirname(dependencies.builtAgentEntry), "cli.mjs");
  if (
    !(await dependencies.fileSystem.exists(
      dependencies.builtAgentEntry,
    )) || !(await dependencies.fileSystem.exists(builtCliEntry))
  ) {
    throw new Error(
      `The connector bundle is missing. Run \`${BUILD_COMMAND}\` before pairing.`,
    );
  }

  const stamp = bundleStamp(await dependencies.fileSystem.readText(dependencies.builtAgentEntry));
  const credentialStore = dependencies.createCredentialStore();
  const client = dependencies.createPairingClient(credentialStore);
  const result = await client.pair(code);

  await writeConfig(
    dependencies.paths,
    {
      gatewayUrl: dependencies.gatewayUrl,
      deviceId: result.deviceId,
      requestedProvider: result.requestedProvider,
    },
    dependencies.fileSystem,
  );
  await dependencies.fileSystem.makeDirectory(
    dependencies.paths.bundleDir,
  );
  // A new pairing supersedes an interrupted Orion install. Never let its
  // pending rollback restore the previous device's scripts on next launch.
  const pending = path.join(dependencies.paths.bundleDir, "..", "previous", "pending");
  if (await dependencies.fileSystem.exists(pending)) {
    await dependencies.fileSystem.removeTree(pending);
  }
  await dependencies.fileSystem.copyFile(builtCliEntry, dependencies.paths.cliEntry);
  await dependencies.fileSystem.copyFile(
    dependencies.builtAgentEntry,
    dependencies.paths.agentEntry,
  );
  await dependencies.fileSystem.writePrivateText(
    path.join(dependencies.paths.bundleDir, "orion-build"), stamp,
  );

  try {
    await dependencies.launchAgent.install(
      dependencies.paths,
      dependencies.nodePath,
      dependencies.runner,
    );
  } catch (error) {
    const detail =
      error instanceof Error ? ` (${error.message})` : "";
    dependencies.output(
      `Paired successfully as device ${result.deviceId}, but the LaunchAgent could not be installed${detail}.`,
    );
    dependencies.output(
      "Run `pnpm --filter @meld/connector cli start` to start the connector in the foreground.",
    );
    return;
  }

  // Installing loaded the job; it has not necessarily stayed up. Give a
  // connector with a rejected credential time to exit "re-pair required", then
  // report what actually happened instead of assuming success.
  const paired = `Paired successfully as device ${result.deviceId}.`;
  await dependencies.waitForConnectorSettle();
  let state: AgentRunState;
  try {
    state = await dependencies.launchAgent.runState(
      dependencies.paths,
      dependencies.runner,
    );
  } catch {
    dependencies.output(
      `${paired} The background connector was installed, but its state could not be confirmed. Run \`pnpm --filter @meld/connector cli status\` to check.`,
    );
    return;
  }

  if (state.status === "running") {
    dependencies.output(`${paired} The background connector is running.`);
    return;
  }

  const why =
    state.status === "stopped" && state.lastExitCode !== null
      ? ` (it exited with code ${state.lastExitCode})`
      : "";
  dependencies.output(
    `${paired} The background connector was installed but is not running${why} — it may need re-pairing. Run \`pnpm --filter @meld/connector cli status\` to check.`,
  );
}

async function status(dependencies: CliDependencies): Promise<void> {
  const config = await readConfig(
    dependencies.paths,
    dependencies.fileSystem,
  );
  const loaded = await dependencies.launchAgent.isLoaded(
    dependencies.paths,
    dependencies.runner,
  );

  dependencies.output(`Device ID: ${config.deviceId}`);
  dependencies.output(`Provider: ${config.requestedProvider}`);
  dependencies.output(`Gateway URL: ${config.gatewayUrl}`);
  dependencies.output(`Loaded: ${loaded ? "yes" : "no"}`);

  const providers = await dependencies.detectProviders();
  dependencies.output("Providers:");
  for (const provider of providers) {
    const version = provider.version ?? "unknown";
    dependencies.output(
      `  ${provider.provider}: ${provider.installation} (${version}), ${provider.authentication}, ${provider.compatibility}`,
    );
  }
  if (
    await dependencies.fileSystem.exists(
      dependencies.paths.logFile,
    )
  ) {
    const log = await dependencies.fileSystem.readText(
      dependencies.paths.logFile,
    );
    const tail = log.split(/\r?\n/).slice(-STATUS_LOG_LINES);
    dependencies.output("Recent agent log:");
    for (const line of tail) {
      dependencies.output(line);
    }
  }
}

async function uninstall(
  dependencies: CliDependencies,
): Promise<void> {
  let deviceId: string | undefined;
  const failures: Error[] = [];

  try {
    if (
      await dependencies.fileSystem.exists(
        dependencies.paths.configFile,
      )
    ) {
      const config = await readConfig(
        dependencies.paths,
        dependencies.fileSystem,
      );
      deviceId = config.deviceId;
    }
  } catch (error) {
    if (!(error instanceof ConnectorConfigError)) {
      failures.push(cleanupFailure("configuration inspection", error));
    }
  }

  try {
      await dependencies.launchAgent.uninstall(
        dependencies.paths,
        dependencies.runner,
      );
  } catch (error) {
    const failure = cleanupFailure("LaunchAgent stop", error);
    throw new Error(
      `${failure.message}. Local state was preserved; retry uninstall after the agent can be stopped.`,
    );
  }
  await attemptCleanup(
    "credential cleanup",
    failures,
    async () => {
      await dependencies.createCredentialStore(deviceId).delete();
    },
  );
  await attemptCleanup(
    "Application Support cleanup",
    failures,
    async () => {
      await dependencies.fileSystem.removeTree(
        dependencies.paths.root,
      );
    },
  );

  const reminder = deviceId
    ? `Revoke device ${deviceId} in the Meld web UI to remove its server-side record.`
    : "If this device appears in Meld, revoke it in the web UI.";
  if (failures.length > 0) {
    dependencies.output(`Local cleanup was incomplete. ${reminder}`);
    throw new AggregateError(
      failures,
      `Connector uninstall completed with errors: ${failures
        .map((failure) => failure.message)
        .join("; ")}`,
    );
  }

  dependencies.output(`Connector uninstalled locally. ${reminder}`);
}

function cleanupFailure(stage: string, error: unknown): Error {
  const detail =
    error instanceof Error ? error.message : "unknown error";
  return new Error(`${stage} failed: ${detail}`);
}

async function attemptCleanup(
  stage: string,
  failures: Error[],
  operation: () => Promise<void>,
): Promise<void> {
  try {
    await operation();
  } catch (error) {
    failures.push(cleanupFailure(stage, error));
  }
}

async function providerKey(args: string[], dependencies: CliDependencies): Promise<void> {
  const action = args[1];
  if (args.length !== 3 || args[2] !== "openrouter" || (action !== "set" && action !== "clear")) {
    throw new Error("Usage: cli key <set|clear> openrouter");
  }
  if (action === "set") {
    await dependencies.keyStore.save((await dependencies.readStdin()).trim());
  } else {
    await dependencies.keyStore.clear();
  }
  // A running connector keeps the old key until the engine restarts.
  await dependencies.restartAgent().catch(() => undefined);
  dependencies.output("Saved. The connector is restarting.");
}

export async function runCli(
  argv: string[],
  dependencies: CliDependencies = runtimeDependencies(),
): Promise<void> {
  const args = argv[0] === "--" ? argv.slice(1) : argv;

  switch (args[0]) {
    case "pair":
      await pair(args, dependencies);
      return;

    case "start":
      if (args.length !== 1) {
        throw new Error("Usage: cli start");
      }
      dependencies.output("Starting the Meld connector in the foreground.");
      await dependencies.startForeground();
      return;

    case "status":
      if (args.length !== 1) {
        throw new Error("Usage: cli status");
      }
      await status(dependencies);
      return;

    case "uninstall":
      if (args.length !== 1) {
        throw new Error("Usage: cli uninstall");
      }
      await uninstall(dependencies);
      return;

    case "key":
      await providerKey(args, dependencies);
      return;

    default:
      throw new Error(
        "Usage: cli <pair --join CODE | start | status | uninstall | key <set|clear> openrouter>",
      );
  }
}

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : "Unknown connector error.";
}

async function main(): Promise<void> {
  try {
    await runCli(process.argv.slice(2));
  } catch (error) {
    console.error(`Meld connector CLI failed: ${errorMessage(error)}`);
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
