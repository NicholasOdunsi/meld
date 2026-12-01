import path from "node:path";
import { ProviderSchema, type Provider } from "@meld/contracts";
import { z } from "zod";
import type { ManagedFileSystem } from "../config/connector-config";
import type { ConnectorPaths } from "../config/paths";
import type {
  CommandResult,
  CommandRunner,
} from "../launchd/command-runner";
import type { ProcessRunner } from "./process-runner";
import { providerRelease } from "./release-manifest";

/** The npm registry the pinned integrity hashes were taken from. */
const REGISTRY = "https://registry.npmjs.org/";

/**
 * How much of a failed command's output is kept for diagnosis.
 *
 * This has to survive being re-wrapped: `ProviderSetup` prefixes the installer's
 * message again, and the result ends up in `provider.setup.failed`, whose
 * `message` the contract caps at 500 characters. A diagnostic that overflowed
 * that cap would make the frame fail validation, so the person would get *no*
 * detail at all rather than a truncated one. 300 leaves room for both wrappers
 * with margin.
 */
export const MAX_DIAGNOSTIC_CHARS = 300;

/**
 * Token shapes that must never survive into a Meld error, however a future npm,
 * registry, or proxy comes to emit them. This is belt-and-braces: the managed
 * npm environment is built from `{}` and points at a Meld-owned config file with
 * no auth token in it, so there is nothing for npm to echo in the first place.
 *
 * Where a shape has a name — a header, an npmrc key, a URL host — the name is
 * kept and only the value replaced, so the diagnostic still says *what* was
 * refused. The shapes are deliberately non-overlapping so that each one is the
 * only thing standing between a given secret and the message, which is what lets
 * every one of them be pinned by a test individually.
 */
const SECRET_SHAPES: [RegExp, string][] = [
  // Provider-style API keys: sk-…, pk-…, rk-…
  [/\b(?:sk|pk|rk)-[A-Za-z0-9_-]{8,}/g, "[redacted]"],
  // GitHub personal access tokens.
  [/\bghp_[A-Za-z0-9]{8,}/g, "[redacted]"],
  // npm automation tokens are `npm_` plus exactly 36 characters. Bounding the
  // length keeps ordinary npm environment names such as `npm_lifecycle_event`
  // and `npm_config_registry` readable.
  [/\bnpm_[A-Za-z0-9]{36}\b/g, "[redacted]"],
  // JSON web tokens.
  [
    /\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+)?/g,
    "[redacted]",
  ],
  // Basic-auth credentials embedded in a registry or proxy URL. npm echoes these
  // verbatim in `request to … failed` and 404 lines, which makes this the single
  // likeliest real leak. The scheme and host survive; the userinfo does not.
  //
  // Only the *scheme* quantifier needs bounding, and it is measurable: against a
  // 100 KB log, a bounded scheme with unbounded userinfo runs in 8 ms, while an
  // unbounded scheme with a 256-character userinfo still takes over 8 seconds.
  // The userinfo bound is therefore deliberately generous — a tight one would buy
  // no speed and would let a long opaque or base64 credential through verbatim,
  // because no other shape here matches URL userinfo (the named-value shapes all
  // require a `name=` or `name:` form).
  [/([A-Za-z][A-Za-z0-9+.-]{0,15}:\/\/)[^\s/@]{1,4096}@/g, "$1[redacted]@"],
  // Any `Authorization:` header, with or without a scheme keyword.
  [
    /(authorization[ \t]*[:=][ \t]*(?:bearer|basic|token|digest)?[ \t]*)\S+/gi,
    "$1[redacted]",
  ],
  // A bare `Bearer <token>`, any capitalisation, with no header name in front.
  [/\b(bearer[ \t]+)[A-Za-z0-9._~+/=-]{8,}/gi, "$1[redacted]"],
  // npmrc and environment `_auth` / `npm_config__auth` assignments. `_authToken`
  // is covered by the named-value shape below, which matches on `token`.
  [/(_auth[ \t]*=[ \t]*)\S+/gi, "$1[redacted]"],
  // Credentials passed as a URL query parameter.
  [/([?&](?:access_token|auth|token|api_key)=)[^&\s]+/gi, "$1[redacted]"],
  // Any named value whose name says it is a secret, including `NPM_TOKEN=…`,
  // `_authToken=…`, and `"apiKey": "…"`.
  // The name parts are bounded rather than `*`: an unbounded quantifier in front
  // of the literal alternation backtracks quadratically over a long run of
  // ordinary characters, which turned a 100 KB npm log into eight seconds of
  // scanning.
  [
    /\b([A-Za-z0-9_]{0,32}(?:token|secret|password|api[_-]?key)[A-Za-z0-9_]{0,32}"?[ \t]*[:=][ \t]*"?)[A-Za-z0-9._~+/-]{8,}/gi,
    "$1[redacted]",
  ],
];

/** Redacts secret-shaped tokens and keeps only the tail of what remains. */
export function redactSecrets(value: string): string {
  return SECRET_SHAPES.reduce(
    (text, [shape, replacement]) => text.replaceAll(shape, replacement),
    value,
  );
}

export function redactDiagnostic(value: string): string {
  const redacted = redactSecrets(value);
  return redacted.length > MAX_DIAGNOSTIC_CHARS
    ? `…${redacted.slice(redacted.length - MAX_DIAGNOSTIC_CHARS)}`
    : redacted;
}

/** The redacted tail of a failed command's output, ready to append to a message. */
function suffix(result: CommandResult): string {
  const combined = [result.stdout, result.stderr ?? ""]
    .map((value) => value.trim())
    .filter((value) => value.length > 0)
    .join("\n");
  const detail = redactDiagnostic(combined);

  return detail.length > 0 ? `: ${detail}` : "";
}

type LockVerdict = "matches" | "unreadable" | "mismatched";

/** Providers that ship as a managed npm CLI (not HTTP API providers). */
export const MANAGED_CLI_PROVIDERS = ["codex", "claude", "grok", "opencode"] as const;
export type ManagedCliProvider = (typeof MANAGED_CLI_PROVIDERS)[number];

export function isManagedCliProvider(
  provider: Provider,
): provider is ManagedCliProvider {
  return (MANAGED_CLI_PROVIDERS as readonly string[]).includes(provider);
}

/** The command name each provider's npm package installs. */
export const PROVIDER_BINARY: Record<ManagedCliProvider, string> = {
  codex: "codex",
  claude: "claude",
  grok: "grok",
  opencode: "opencode",
};

/**
 * The environment variable each official client reads for its own isolated
 * configuration directory. Meld points them at its private tree so a managed
 * login can never touch the user's own `~/.codex` or `~/.claude`.
 */
export const PROVIDER_CONFIG_VARIABLE: Record<ManagedCliProvider, string> = {
  codex: "CODEX_HOME",
  claude: "CLAUDE_CONFIG_DIR",
  grok: "GROK_HOME",
  // OpenCode has no single home variable; it follows the XDG base directories,
  // which managedProviderEnvironment points at subdirectories of its home.
  opencode: "XDG_CONFIG_HOME",
};

/**
 * Variables that must never reach a provider process: API keys, auth tokens,
 * cloud credentials, and proxy overrides.
 *
 * A process Meld spawns itself gets an environment built from `{}`, so this list
 * is not what protects it.
 *
 * **The login path no longer depends on this list either.** It used to `unset`
 * these names before running the visible login, but subtracting from an inherited
 * environment only removes the names somebody thought of, and the misses were the
 * ones that mattered — `CLAUDE_CODE_USE_BEDROCK` and `CLAUDE_CODE_USE_VERTEX`
 * (subscription auth replaced by cloud credentials), AWS *pointer* variables that
 * name a credentials file by absolute path, and `NODE_OPTIONS` (arbitrary code
 * into a `#!/usr/bin/env node` shim). The login script now constructs its
 * environment with `env -i`, so nothing unlisted reaches the child by
 * construction and no enumeration has to keep pace with provider releases.
 *
 * The list is kept and exported as the shared set of *sentinels* for asserting
 * that property, and for the child-environment work to consume rather than
 * restate, so the two cannot drift apart.
 */
export const FORBIDDEN_CHILD_VARIABLES: readonly string[] = [
  "ALL_PROXY",
  "ANTHROPIC_API_KEY",
  "ANTHROPIC_AUTH_TOKEN",
  "ANTHROPIC_BASE_URL",
  "AWS_ACCESS_KEY_ID",
  "AWS_SECRET_ACCESS_KEY",
  "AWS_SESSION_TOKEN",
  "CLAUDE_CODE_OAUTH_TOKEN",
  "CODEX_ACCESS_TOKEN",
  "GOOGLE_APPLICATION_CREDENTIALS",
  "HTTPS_PROXY",
  "HTTP_PROXY",
  "OPENAI_API_KEY",
  "OPENAI_BASE_URL",
  "DEEPSEEK_API_KEY",
  "all_proxy",
  "http_proxy",
  "https_proxy",
  "npm_config_https_proxy",
  "npm_config_proxy",
];

export type ProviderInstallFailure =
  | "unsupported-platform"
  | "unmanaged-prefix"
  | "install-failed"
  | "lock-mismatch"
  | "missing-executable"
  | "version-mismatch"
  | "activation-failed";

export class ProviderInstallError extends Error {
  override readonly name = "ProviderInstallError";
  readonly reason: ProviderInstallFailure;

  constructor(reason: ProviderInstallFailure, message: string) {
    super(message);
    this.reason = reason;
  }
}

export interface ProviderInstallerDependencies {
  paths: ConnectorPaths;
  fileSystem: ManagedFileSystem;
  /** Runs the private runtime's npm; never a package manager from `PATH`. */
  runner: CommandRunner;
  /** Runs the managed provider binary itself, through the one choke point. */
  processRunner: ProcessRunner;
  platform: string;
}

export interface ProviderInstallation {
  provider: Provider;
  version: string;
  executable: string;
  alreadyInstalled: boolean;
}

const LockEntrySchema = z.object({
  version: z.string().optional(),
  resolved: z.string().optional(),
  integrity: z.string().optional(),
});

const LockSchema = z.object({
  packages: z.record(z.string(), LockEntrySchema),
});

/** Where the managed npm prefix puts the provider's command. */
export function managedProviderExecutable(
  root: string,
  provider: ManagedCliProvider,
): string {
  return path.join(root, "node_modules", ".bin", PROVIDER_BINARY[provider]);
}

/** The Meld-owned npm cache; never the user's `~/.npm`. */
function npmCacheDir(paths: ConnectorPaths): string {
  return path.join(paths.root, "cache", "npm");
}

/**
 * Builds a managed environment from `{}` rather than filtering
 * `process.env`, so nothing inherited — no API key, no proxy, no npm registry
 * override — can reach a provider process or the private npm.
 */
export function managedProviderEnvironment(
  paths: ConnectorPaths,
  provider: ManagedCliProvider,
): Record<string, string> {
  const home = paths.providerHome(provider);
  const pathDirs = [path.dirname(paths.runtimeNode), "/usr/bin", "/bin"];
  // Claude alone leads with the `security` shim. Under its isolated HOME it has
  // no login keychain, so its keychain-first credential store would hang on a
  // "keychain not found" dialog and then discard the refreshed token; the shim
  // fails that lookup fast so Claude uses its file store instead and the token
  // sustains itself. Codex keeps its own file-based auth and needs no shim. See
  // ensureSecurityShim, which writes the file this directory holds.
  if (provider === "claude") {
    pathDirs.unshift(paths.securityShimDir);
  }
  const environment: Record<string, string> = {
    PATH: pathDirs.join(":"),
    HOME: home,
    [PROVIDER_CONFIG_VARIABLE[provider]]: home,
  };
  if (provider === "opencode") {
    environment.XDG_CONFIG_HOME = path.join(home, "config");
    environment.XDG_DATA_HOME = path.join(home, "data");
    environment.XDG_CACHE_HOME = path.join(home, "cache");
    environment.XDG_STATE_HOME = path.join(home, "state");
  }
  if (provider === "claude") {
    // On a complex reply Claude runs adaptive extended thinking and then cannot
    // fit a schema-valid StructuredOutput within its default five retries,
    // failing the whole task with error_max_structured_output_retries. Capping
    // the thinking budget keeps that reasoning from spiralling, and a larger
    // retry budget gives the structured reply the extra attempts it needs. Both
    // are read by the managed client from its environment.
    environment.MAX_THINKING_TOKENS = MANAGED_CLAUDE_MAX_THINKING_TOKENS;
    environment.MAX_STRUCTURED_OUTPUT_RETRIES =
      MANAGED_CLAUDE_MAX_STRUCTURED_OUTPUT_RETRIES;
  }
  return environment;
}

/** One entry of the T3 engine's persisted provider-instance environment array. */
export interface ProviderInstanceEnvironmentVariable {
  name: string;
  value: string;
  sensitive: boolean;
}

/**
 * The subset of `managedProviderEnvironment` that the T3 engine's own driver
 * process must also see, via the provider instance's `environment` array.
 * The pinned grok and opencode drivers do not read `config.homePath`; without
 * these overrides a managed login and an engine build session resolve
 * different home directories for the same provider. These values are literal
 * paths, never secrets, so `sensitive` is always `false`.
 */
export function providerInstanceEnvironment(
  paths: ConnectorPaths,
  provider: ManagedCliProvider,
): ProviderInstanceEnvironmentVariable[] | undefined {
  if (provider === "grok") {
    return [
      { name: "GROK_HOME", value: paths.providerHome("grok"), sensitive: false },
    ];
  }
  if (provider === "opencode") {
    const home = paths.providerHome("opencode");
    return (
      [
        ["XDG_CONFIG_HOME", path.join(home, "config")],
        ["XDG_DATA_HOME", path.join(home, "data")],
        ["XDG_CACHE_HOME", path.join(home, "cache")],
        ["XDG_STATE_HOME", path.join(home, "state")],
      ] as const
    ).map(([name, value]) => ({ name, value, sensitive: false }));
  }
  return undefined;
}

/** Bounds Claude's extended thinking so it does not spiral on complex replies. */
const MANAGED_CLAUDE_MAX_THINKING_TOKENS = "8000";

/** Above the client's default of five, so a schema-valid reply lands reliably. */
const MANAGED_CLAUDE_MAX_STRUCTURED_OUTPUT_RETRIES = "10";

function isInside(parent: string, child: string): boolean {
  const relative = path.relative(parent, child);
  return (
    relative.length > 0 &&
    !relative.startsWith("..") &&
    !path.isAbsolute(relative)
  );
}

export class ProviderInstaller {
  private readonly paths: ConnectorPaths;
  private readonly fileSystem: ManagedFileSystem;
  private readonly runner: CommandRunner;
  private readonly processRunner: ProcessRunner;
  private readonly platform: string;

  constructor(dependencies: ProviderInstallerDependencies) {
    this.paths = dependencies.paths;
    this.fileSystem = dependencies.fileSystem;
    this.runner = dependencies.runner;
    this.processRunner = dependencies.processRunner;
    this.platform = dependencies.platform;
  }

  /**
   * Installs the pinned provider release into its own version directory with the
   * private runtime's npm and a Meld-owned cache, verifies the lockfile against
   * the pinned integrity hash and the binary against the pinned version, and
   * only then swaps the `current` symlink by an atomic rename. Every failure
   * path leaves `current` — and therefore the previously working version —
   * exactly where it was.
   */
  async install(provider: Provider): Promise<ProviderInstallation> {
    const requested = ProviderSchema.parse(provider);
    if (!isManagedCliProvider(requested)) {
      throw new ProviderInstallError(
        "unsupported-platform",
        `${requested} is an API-key provider and has no managed CLI install.`,
      );
    }

    if (this.platform !== "darwin") {
      throw new ProviderInstallError(
        "unsupported-platform",
        "Managed AI providers require macOS 13 or newer.",
      );
    }

    const release = providerRelease(requested);
    const versionDir = this.assertManagedPrefix(requested, release.version);
    const executable = managedProviderExecutable(versionDir, requested);

    // The provider's isolated config directory doubles as its `HOME`, so it has
    // to exist before the client is ever run.
    await this.fileSystem.makeDirectory(this.paths.providerHome(requested));

    if (await this.isHealthy(requested, release.version, versionDir)) {
      await this.pointCurrentAt(requested, versionDir);
      return {
        provider: requested,
        version: release.version,
        executable,
        alreadyInstalled: true,
      };
    }

    const active =
      (await this.fileSystem.readSymlink(
        this.paths.providerCurrent(requested),
      )) === versionDir;

    if (!active && (await this.fileSystem.exists(versionDir))) {
      // A half-written tree from an earlier attempt is not what `current`
      // points at, so it can be cleared before this attempt reuses the slot.
      await this.fileSystem.removeTree(versionDir);
    }

    try {
      await this.runNpmInstall(requested, versionDir, release.version);
      await this.verifyLock(requested, versionDir);
      await this.verifyExecutable(requested, versionDir, executable);
    } catch (error) {
      if (!active) {
        await this.discard(versionDir);
      }
      throw error;
    }

    await this.pointCurrentAt(requested, versionDir);

    return {
      provider: requested,
      version: release.version,
      executable,
      alreadyInstalled: false,
    };
  }

  /**
   * The npm prefix must be inside Meld's own providers tree. This is what makes
   * a global prefix (`/usr/local`), a traversal, or any other unmanaged
   * destination a hard refusal rather than an install.
   */
  private assertManagedPrefix(provider: ManagedCliProvider, version: string): string {
    const versionDir = path.resolve(
      this.paths.providerVersion(provider, version),
    );

    if (
      !isInside(path.resolve(this.paths.providersRoot), versionDir) ||
      !isInside(versionDir, managedProviderExecutable(versionDir, provider))
    ) {
      throw new ProviderInstallError(
        "unmanaged-prefix",
        "Refusing to install a managed provider outside Meld's private providers directory.",
      );
    }

    return versionDir;
  }

  private async runNpmInstall(
    provider: ManagedCliProvider,
    versionDir: string,
    version: string,
  ): Promise<void> {
    const release = providerRelease(provider);
    const cache = npmCacheDir(this.paths);
    await this.fileSystem.makeDirectory(versionDir);
    await this.fileSystem.makeDirectory(cache);

    const result = await this.runner.run(
      this.paths.runtimeNpm,
      [
        "install",
        "--prefix",
        versionDir,
        "--save-exact",
        "--ignore-scripts=false",
        `${release.package}@${version}`,
      ],
      {
        cwd: versionDir,
        env: {
          ...managedProviderEnvironment(this.paths, provider),
          npm_config_cache: cache,
          npm_config_registry: REGISTRY,
          // npm refuses to load one file as both user- and global-config
          // ("double-loading config ... as global, previously loaded as
          // user"), so point each slot at a distinct Meld-owned path. Both
          // stay inside the Meld cache, isolating the install from the user's
          // ~/.npmrc and the system global npmrc.
          npm_config_userconfig: path.join(this.paths.root, "cache", "npmrc"),
          npm_config_globalconfig: path.join(
            this.paths.root,
            "cache",
            "global-npmrc",
          ),
          npm_config_audit: "false",
          npm_config_fund: "false",
          npm_config_update_notifier: "false",
        },
      },
    );

    if (result.code !== 0) {
      // npm failure is the likeliest live failure — 429, offline, a cache
      // EACCES, a proxy refusal — so its own diagnostic is what makes the
      // difference between a fixable report and "exit code 1". It is redacted
      // and tail-bounded rather than dropped.
      throw new ProviderInstallError(
        "install-failed",
        `Installing the managed ${provider} client failed with exit code ${
          result.code
        }${suffix(result)}`,
      );
    }
  }

  /**
   * The lockfile on disk must name exactly the pinned version, the pinned npm
   * integrity hash, and the public registry. Anything else means the bytes in the
   * version directory are not the release Meld reviewed.
   */
  private async lockVerdict(
    provider: ManagedCliProvider,
    versionDir: string,
  ): Promise<LockVerdict> {
    const release = providerRelease(provider);
    const lockFile = path.join(versionDir, "package-lock.json");

    let parsed: z.infer<typeof LockSchema>;
    try {
      const value: unknown = JSON.parse(
        await this.fileSystem.readText(lockFile),
      );
      parsed = LockSchema.parse(value);
    } catch {
      return "unreadable";
    }

    const entry = parsed.packages[`node_modules/${release.package}`];

    if (
      entry?.version !== release.version ||
      entry.integrity !== release.integrity ||
      !entry.resolved?.startsWith(REGISTRY)
    ) {
      return "mismatched";
    }

    return "matches";
  }

  private async verifyLock(
    provider: ManagedCliProvider,
    versionDir: string,
  ): Promise<void> {
    const verdict = await this.lockVerdict(provider, versionDir);

    if (verdict === "unreadable") {
      throw new ProviderInstallError(
        "lock-mismatch",
        `The managed ${provider} installation produced no readable package-lock.json.`,
      );
    }
    if (verdict === "mismatched") {
      throw new ProviderInstallError(
        "lock-mismatch",
        `The managed ${provider} lockfile does not match the pinned release.`,
      );
    }
  }

  private async verifyExecutable(
    provider: ManagedCliProvider,
    versionDir: string,
    executable: string,
  ): Promise<void> {
    if (
      !isInside(versionDir, executable) ||
      !(await this.fileSystem.exists(executable))
    ) {
      throw new ProviderInstallError(
        "missing-executable",
        `The managed ${provider} installation left no executable in its version directory.`,
      );
    }

    const release = providerRelease(provider);
    if (
      !(await this.reportsVersion(
        executable,
        provider,
        release.version,
        versionDir,
      ))
    ) {
      throw new ProviderInstallError(
        "version-mismatch",
        `The managed ${provider} client did not report version ${release.version}.`,
      );
    }
  }

  /**
   * Runs `<managed binary> --version` and looks for the pinned version inside
   * the banner (`codex-cli 0.146.0`, `2.1.220 (Claude Code)`). A process that
   * cannot be spawned at all — a missing, non-executable, or truncated
   * binary — is simply "not this version", never a raw errno.
   */
  private async reportsVersion(
    executable: string,
    provider: ManagedCliProvider,
    version: string,
    cwd: string,
  ): Promise<boolean> {
    try {
      const result = await this.processRunner.run({
        executable,
        args: ["--version"],
        cwd,
        env: managedProviderEnvironment(this.paths, provider),
      });
      return result.code === 0 && result.stdout.includes(version);
    } catch {
      return false;
    }
  }

  /**
   * Whether an already-present version directory can be reused as it stands.
   *
   * The lockfile is checked here and not only after an install, because npm
   * leaves a working `.bin/<binary>` behind even when the tree it resolved was
   * rejected. Without this check a rejected `lock-mismatch` would be laundered
   * into `alreadyInstalled: true` the next time the person pressed Connect,
   * activating the very tree that had just been refused.
   */
  private async isHealthy(
    provider: ManagedCliProvider,
    version: string,
    versionDir: string,
  ): Promise<boolean> {
    const executable = managedProviderExecutable(versionDir, provider);

    if (!(await this.fileSystem.exists(executable))) {
      return false;
    }
    if ((await this.lockVerdict(provider, versionDir)) !== "matches") {
      return false;
    }
    return this.reportsVersion(executable, provider, version, versionDir);
  }

  private async discard(target: string): Promise<void> {
    try {
      await this.fileSystem.removeTree(target);
    } catch {
      // Best-effort cleanup must not mask the failure that triggered it.
    }
  }

  private async pointCurrentAt(
    provider: Provider,
    target: string,
  ): Promise<void> {
    const current = this.paths.providerCurrent(provider);
    if ((await this.fileSystem.readSymlink(current)) === target) {
      return;
    }

    const temporaryLink = path.join(
      path.dirname(current),
      `.current-${process.pid}-${Date.now()}`,
    );

    try {
      await this.fileSystem.makeDirectory(path.dirname(current));
      await this.fileSystem.removeTree(temporaryLink);
      await this.fileSystem.createSymlink(target, temporaryLink);
      await this.fileSystem.rename(temporaryLink, current);
    } catch (error) {
      await this.discard(temporaryLink);
      throw new ProviderInstallError(
        "activation-failed",
        `Activating the managed ${provider} client failed: ${
          error instanceof Error ? error.message : "unknown activation error"
        }`,
      );
    }
  }
}
