import { z } from "zod";
import type { ManagedCliProvider } from "./provider-installer";

/**
 * Provider-agnostic floating identifiers. Whichever provider they are handed
 * to, they name "whatever model is current", which is exactly the per-machine
 * drift the pin exists to prevent — so no provider may be pinned to one.
 */
const FLOATING_MODEL_NAMES = new Set(["latest", "default"]);

/**
 * Claude accepts either an alias (`opus`, `sonnet`, `fable`) or a full model
 * name on `--model`. Aliases can silently follow a different model over time,
 * so the manifest pins the full name and refuses the aliases outright.
 */
const CLAUDE_MODEL_ALIASES = new Set(["opus", "sonnet", "haiku", "fable"]);

const ExactVersionSchema = z
  .string()
  .regex(
    /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/,
    "version must be an exact major.minor.patch release, never a tag or range",
  );

const Sha256Schema = z
  .string()
  .regex(/^[0-9a-f]{64}$/, "sha256 must be 64 lowercase hex characters");

const IntegritySchema = z
  .string()
  .regex(
    /^sha512-[A-Za-z0-9+/]{86}==$/,
    "integrity must be a base64 sha512 npm integrity hash",
  );

const NodeArtifactUrlSchema = z.string().refine((value) => {
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    return false;
  }
  return (
    url.protocol === "https:" &&
    url.hostname === "nodejs.org" &&
    url.pathname.endsWith(".tar.gz")
  );
}, "url must be an https nodejs.org tarball");

const ModelSchema = z
  .string()
  .min(1, "model must be pinned")
  .refine(
    (value) => value.trim() === value && value.trim().length > 0,
    "model must be an exact, nonblank model name",
  )
  .refine(
    (value) => !FLOATING_MODEL_NAMES.has(value),
    "model must name one model, not a floating identifier",
  );

const NodeArtifactSchema = z
  .object({ url: NodeArtifactUrlSchema, sha256: Sha256Schema })
  .strict();

const NodeReleaseSchema = z
  .object({
    version: ExactVersionSchema,
    darwin: z
      .object({ arm64: NodeArtifactSchema, x64: NodeArtifactSchema })
      .strict(),
  })
  .strict();

const ProviderReleaseSchema = z
  .object({
    package: z
      .string()
      .regex(
        /^(?:@[a-z0-9][a-z0-9-]*\/)?[a-z0-9][a-z0-9.-]*$/,
        "package must be an npm package name",
      ),
    version: ExactVersionSchema,
    integrity: IntegritySchema,
    models: z.array(ModelSchema).min(1).max(20),
    defaultModel: ModelSchema,
  })
  .strict();

const ClaudeReleaseSchema = ProviderReleaseSchema.extend({
  models: z.array(
    ModelSchema.refine(
      (value) => !CLAUDE_MODEL_ALIASES.has(value),
      "model must be a full Claude model name, not an alias",
    ),
  ).min(1).max(20),
  defaultModel: ModelSchema.refine(
    (value) => !CLAUDE_MODEL_ALIASES.has(value),
    "model must be a full Claude model name, not an alias",
  ),
});

const EngineReleaseSchema = z
  .object({ package: z.literal("t3"), version: ExactVersionSchema, integrity: IntegritySchema })
  .strict();

export const ReleaseManifestSchema = z
  .object({
    node: NodeReleaseSchema,
    engine: EngineReleaseSchema,
    providers: z
      .object({
        codex: ProviderReleaseSchema,
        claude: ClaudeReleaseSchema,
        grok: ProviderReleaseSchema,
        opencode: ProviderReleaseSchema,
      })
      .strict(),
  })
  .strict();

export type ReleaseManifest = z.infer<typeof ReleaseManifestSchema>;
export type NodeArtifact = z.infer<typeof NodeArtifactSchema>;
export type ProviderRelease = z.infer<typeof ProviderReleaseSchema>;
export type SupportedArchitecture = keyof ReleaseManifest["node"]["darwin"];

export const RELEASES = ReleaseManifestSchema.parse({
  node: {
    version: "24.8.0",
    darwin: {
      arm64: {
        url: "https://nodejs.org/dist/v24.8.0/node-v24.8.0-darwin-arm64.tar.gz",
        sha256:
          "d81191a1866760eb918caa976c023036bc1fc7405ea31b148905211522045767",
      },
      x64: {
        url: "https://nodejs.org/dist/v24.8.0/node-v24.8.0-darwin-x64.tar.gz",
        sha256:
          "6fd8496b59baa8f86a24e3eb03308b763091716ffc6b6e1094d1a5e5696dd6dd",
      },
    },
  },
  engine: {
    package: "t3",
    version: "0.1.11",
    integrity:
      "sha512-LwGw1MBUrKJfqjTl/75QpAPbD3TBoyyPA8NgNrQh0yb0cQHGzoOBYuHcZa17rRcbLAULGCf9Bn/9ntEYUmxlLw==",
  },
  providers: {
    codex: {
      package: "@openai/codex",
      version: "0.171.0",
      integrity:
        "sha512-1IOFzL2Xg86tLdw6kDo3GoKbkQENgQi7TI6rlEvN132R7ngSw7SNOIQoTcnKzSZZ8kf9N9GynCweSoaFbqk2Eg==",
      // ChatGPT-authenticated Codex currently serves the GPT-5.6 family
      // (Terra/Sol/Luna). Keep gpt-5.5/gpt-5.4 for API-key sessions.
      models: [
        "gpt-5.6-terra",
        "gpt-5.6-sol",
        "gpt-5.6-luna",
        "gpt-5.5",
        "gpt-5.4",
      ],
      defaultModel: "gpt-5.6-terra",
    },
    claude: {
      package: "@anthropic-ai/claude-code",
      version: "2.1.331",
      integrity:
        "sha512-E6IE7pon8YAtlzIBB0yhhQgopGvsYuSjnCaoP9ATw64T/f3I4ZfwVcj5jWV9yD7XkrSQZCwO7PgS+qMcP817gA==",
      models: [
        "claude-opus-4-8",
        "claude-sonnet-4-5",
        "claude-haiku-4-5",
      ],
      defaultModel: "claude-opus-4-8",
    },
    grok: {
      package: "@xai-official/grok",
      version: "1.0.77",
      integrity:
        "sha512-zNGi+PGXR/cxL3URtxEIHX91Lm06jOb28ra98FWEO9keIJOO83Pr67rpmLtwufp7A51NvMM4Nm0Kh77/9l9rQg==",
      models: ["grok-build"],
      defaultModel: "grok-build",
    },
    // Open-source models are reached through OpenRouter, so the model ids carry
    // the `openrouter/` provider prefix OpenCode expects.
    opencode: {
      package: "opencode-ai",
      version: "1.15.13",
      integrity:
        "sha512-9LvgcILITiYPsKrBYSHQYR4ur/WBQYMHN5jEnboa/NVboPyl+WBGgvDHQ2SJasPpBmCAd2YTTorz2uMbcF7Hhw==",
      models: [
        "openrouter/qwen/qwen3-coder-next",
        "openrouter/moonshotai/kimi-k2.7-code",
        "openrouter/z-ai/glm-5.3",
        "openrouter/deepseek/deepseek-v3.2",
      ],
      defaultModel: "openrouter/qwen/qwen3-coder-next",
    },
  },
});

export function isSupportedArchitecture(
  architecture: string,
): architecture is SupportedArchitecture {
  return architecture === "arm64" || architecture === "x64";
}

export function nodeArtifact(architecture: string): NodeArtifact {
  if (!isSupportedArchitecture(architecture)) {
    throw new Error(
      `Meld does not support the ${architecture} architecture. Meld requires an ARM64 or x64 Mac.`,
    );
  }

  return RELEASES.node.darwin[architecture];
}

export function providerRelease(provider: ManagedCliProvider): ProviderRelease {
  return RELEASES.providers[provider];
}

export function nodeArchiveName(
  architecture: SupportedArchitecture,
): string {
  return `node-v${RELEASES.node.version}-darwin-${architecture}.tar.gz`;
}
