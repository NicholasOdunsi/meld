import { writeFile } from "node:fs/promises";
import { join } from "node:path";
import type { TaskErrorCode } from "@meld/contracts";
import { taskChildEnvironment } from "../security/child-environment";
import { ProcessRunError } from "./process-runner";
import {
  classifyProviderFailure,
  fallbackRoomReplyFromProse,
  forbiddenCapability,
  objectField,
  parseProviderOutput,
  providerFailure,
  stringField,
  structuredPayload,
  validateTaskResult,
  type ProviderAdapter,
  type ProviderAdapterDependencies,
  type ProviderAdapterRequest,
  type ProviderEvent,
  type TaskResultVerdict,
} from "./provider-adapter";
import { managedProviderExecutable } from "./provider-installer";
import { RELEASES } from "./release-manifest";

const PROVIDER = "codex" as const;

/**
 * The corrected, verified invocation for the pinned `@openai/codex` release.
 *
 * `exec` is already non-interactive, so the original `--ask-for-approval never`
 * is gone — it is a top-level `codex` flag and a hard parse error on `exec`.
 * `--skip-git-repo-check` is required because the task workspace is deliberately
 * not a git repository. `--sandbox read-only` governs any command execution, and
 * `--ephemeral`, `--ignore-user-config`, and `--ignore-rules` keep the run from
 * reading the user's own Codex configuration or project rules. The model is
 * pinned from the release manifest so cost and behaviour do not drift per
 * machine, and the prompt is passed positionally with stdin closed at once, or
 * Codex blocks reading additional input from stdin.
 */
function codexArguments(
  request: ProviderAdapterRequest,
  fullPrompt: string,
  images: string[],
): string[] {
  return [
    ...(request.webSearch ? ["--search"] : []),
    "exec",
    "--ephemeral",
    "--sandbox",
    "read-only",
    "--skip-git-repo-check",
    "--ignore-user-config",
    "--ignore-rules",
    "--json",
    "--model",
    request.model && RELEASES.providers.codex.models.includes(request.model)
      ? request.model
      : RELEASES.providers.codex.defaultModel,
    "--output-schema",
    request.workspace.responseSchemaFile,
    // --image accepts multiple values. Terminate options before the stdin marker.
    ...images.map(path => `--image=${path}`),
    ...(images.length ? ["--"] : []),
    fullPrompt,
  ];
}

/**
 * The Codex event names the pre-flight observed on the pinned release:
 * `thread.started`, `turn.started`, `turn.completed`, `turn.failed`, and
 * `error`, with completed work carried on `item.completed` items. Any item whose
 * type names a capability — a command, a tool, a patch, a file change, an MCP or
 * browser call — aborts the task; a content-only turn produces none of them.
 */
export function createCodexAdapter(
  dependencies: ProviderAdapterDependencies,
): ProviderAdapter {
  const { paths, processRunner } = dependencies;

  return {
    provider: PROVIDER,
    async run(request) {
      if (request.signal?.aborted) {
        return [providerFailure(PROVIDER, "cancelled")];
      }

      const fullPrompt = `${request.systemPrompt}\n\n${request.prompt}`;
      const executable = managedProviderExecutable(
        paths.providerCurrent(PROVIDER),
        PROVIDER,
      );

      let result;
      try {
        const images = await Promise.all((request.images ?? []).map(async (image, index) => {
          const path = join(request.workspace.directory, `circle-${index}.jpg`);
          await writeFile(path, Buffer.from(image, "base64"), { mode: 0o600, flag: "wx" });
          return path;
        }));
        // A file-backed screen can exceed the OS argument length limit.
        const pipe = images.length > 0 || Buffer.byteLength(fullPrompt) > 100_000;
        result = await processRunner.run({
          executable,
          args: codexArguments(request, pipe ? "-" : fullPrompt, images),
          stdin: pipe ? fullPrompt : undefined,
          cwd: request.workspace.directory,
          env: taskChildEnvironment(
            paths,
            PROVIDER,
            request.workspace.directory,
          ),
          signal: request.signal,
        });
      } catch (error) {
        if (error instanceof ProcessRunError && error.reason === "aborted") {
          return [providerFailure(PROVIDER, "cancelled")];
        }
        return [providerFailure(PROVIDER, "provider_unavailable")];
      }

      if (result.aborted) {
        return [providerFailure(PROVIDER, "cancelled")];
      }

      return interpret(result, request);
    },
  };
}

function interpret(
  result: {
    stdout: string;
    stderr: string;
    code: number | null;
    stdoutTruncated: boolean;
  },
  request: ProviderAdapterRequest,
): readonly ProviderEvent[] {
  const parsed = parseProviderOutput({
    stdout: result.stdout,
    stderr: result.stderr,
    code: result.code,
    signal: null,
    aborted: false,
    stdoutTruncated: result.stdoutTruncated,
    stderrTruncated: false,
  });

  if (!parsed.ok) {
    return [providerFailure(PROVIDER, parsed.code, parsed.reason)];
  }

  // A client that produced nothing on stdout is classified from its stderr —
  // the login prompt, the usage-limit line — never echoed.
  if (parsed.events.length === 0) {
    return [
      providerFailure(PROVIDER, exitFailure(result.code, result.stderr)),
    ];
  }

  const events: ProviderEvent[] = [{ type: "progress", label: "Working" }];
  let failure: TaskErrorCode | undefined;
  let structured: Extract<TaskResultVerdict, { ok: true }>["result"] | undefined;
  // The model's own prose from completed agent_message items that never
  // parsed as the structured payload, kept so a run that produced a real
  // answer without ever emitting valid JSON still has something to fall back
  // to instead of failing outright.
  const prose: string[] = [];

  for (const event of parsed.events) {
    const type = stringField(event, "type");

    if (type === "error" || type === "turn.failed") {
      const detail =
        stringField(event, "message") ||
        stringField(objectField(event, "error"), "message");
      failure ??= classifyProviderFailure(`${detail} ${result.stderr}`);
      continue;
    }

    if (type === "item.started" || type === "item.completed") {
      const item = objectField(event, "item");
      const itemType = stringField(item, "type");

      if (forbiddenCapability(itemType, request.webSearch)) {
        return [providerFailure(PROVIDER, "security_boundary_violated")];
      }

      if (itemType === "agent_message" && item) {
        const text = stringField(item, "text");
        const payload = structuredPayload(text);
        if (payload === undefined) {
          if (type === "item.completed" && text.length > 0) {
            events.push({ type: "text_delta", text });
            prose.push(text);
          }
          continue;
        }
        const verdict = validateTaskResult(
          payload,
          request.manifest,
          request.kind,
        );
        if (!verdict.ok) {
          return [providerFailure(PROVIDER, verdict.code, verdict.reason)];
        }
        structured = verdict.result;
      }
    }
  }

  if (structured) {
    events.push({ type: "completed", result: structured });
    return events;
  }

  // Only fall back to prose when nothing was classified as an actual error --
  // a run that hit a real failure (usage limit, auth, ...) must still report
  // that failure rather than have leftover prose paper over it.
  if (!failure) {
    const fallback = fallbackRoomReplyFromProse(
      prose,
      request.manifest,
      request.kind,
    );
    if (fallback) {
      events.push({ type: "completed", result: fallback });
      return events;
    }
  }

  return failure
    ? [providerFailure(PROVIDER, failure)]
    : [providerFailure(PROVIDER, "malformed_output", "reply had no JSON result")];
}

/** Classifies a client that exited with no events at all. */
function exitFailure(code: number | null, stderr: string): TaskErrorCode {
  if (stderr.trim().length > 0) {
    const classified = classifyProviderFailure(stderr);
    if (classified !== "unknown") {
      return classified;
    }
  }
  return code === 0 ? "malformed_output" : "provider_unavailable";
}
