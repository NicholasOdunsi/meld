import { randomUUID } from "node:crypto";
import { mkdtempSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import path from "node:path";
import { AIContextPackageSchema, type AIContextPackage, type Provider } from "@meld/contracts";
import { connectorPaths, type ConnectorPaths } from "../../config/paths";
import { createClaudeAdapter } from "../../providers/claude-adapter";
import { createCodexAdapter } from "../../providers/codex-adapter";
import { nodeProcessRunner, type ProcessRunner } from "../../providers/process-runner";
import { TaskExecutionError, TaskExecutor } from "../../tasks/task-executor";

const PROVIDERS = ["codex", "claude"] as const;

export function evalProvider(): Provider {
  const name = process.env.WALY_EVAL_PROVIDER ?? "codex";
  const provider = PROVIDERS.find((item) => item === name);
  if (!provider) throw new Error(`WALY_EVAL_PROVIDER must be one of ${PROVIDERS.join(", ")}.`);
  return provider;
}

export interface TaskRun {
  ms: number;
  payload: unknown;
  /** The connector's error, as the product would report it. Null when the task completed. */
  error: string | null;
  /** The last thing the model wrote. Kept only for a failed task, so the report can quote it. */
  raw: string | null;
}

/** The account or CLI couldn't answer. This says nothing about Waly, so the eval stops instead of scoring it. */
export class ProviderOutage extends Error {}
// "unknown" belongs here: the Claude adapter reports a used-up session limit that way.
const OUTAGES = new Set(["usage_limit_reached", "authentication_required", "unknown"]);

let calls = 0;
export const providerCalls = () => calls;

/**
 * `WALY_EVAL_CLAUDE` is a `claude` of your own, used with the login your shell already has. Orion's
 * managed CLI, its sign-in and its folders are then left alone: everything it would read from them
 * comes from an empty temporary home.
 */
function providerSetup(provider: Provider): { paths: ConnectorPaths; processRunner: ProcessRunner } {
  const cli = process.env.WALY_EVAL_CLAUDE;
  if (!cli) {
    const paths = { ...connectorPaths(homedir()), tasksRoot: mkdtempSync(path.join(tmpdir(), "waly-eval-")) };
    return { paths, processRunner: nodeProcessRunner };
  }
  if (provider !== "claude") throw new Error("WALY_EVAL_CLAUDE needs WALY_EVAL_PROVIDER=claude.");
  const env = Object.fromEntries(Object.entries(process.env).flatMap(([name, value]) => (
    value !== undefined && !name.startsWith("CLAUDE") ? [[name, value]] : []
  )));
  return {
    paths: connectorPaths(mkdtempSync(path.join(tmpdir(), "waly-eval-home-"))),
    processRunner: {
      // No settings of yours either: no hooks, plugins or memory that the product's runs don't have.
      run: (invocation) => nodeProcessRunner.run({
        ...invocation, executable: cli, args: ["--setting-sources", "", ...invocation.args], env,
      }),
    },
  };
}

/**
 * One real provider run through the connector's own executor: the shipped prompt, schema, time limit
 * and validation. Unless `WALY_EVAL_CLAUDE` is set, it uses the signed-in CLI that the installed
 * connector manages, but its own temporary task folder. It never contacts the gateway or a database.
 */
export async function runTask(
  kind: AIContextPackage["kind"],
  instruction: string,
  extra: Partial<AIContextPackage> = {},
): Promise<TaskRun> {
  const provider = evalProvider();
  const { paths, processRunner: runner } = providerSetup(provider);
  let stdout = "";
  const processRunner: ProcessRunner = {
    async run(invocation) {
      const result = await runner.run(invocation);
      stdout = result.stdout;
      return result;
    },
  };
  const executor = new TaskExecutor({
    paths,
    adapters: {
      codex: createCodexAdapter({ paths, processRunner }),
      claude: createClaudeAdapter({ paths, processRunner }),
    },
  });
  const taskId = randomUUID();
  const attemptId = randomUUID();
  const started = Date.now();
  calls += 1;
  try {
    const envelope = await executor.execute({
      taskId,
      attemptId,
      provider,
      context: AIContextPackageSchema.parse({
        taskId,
        initiatingUserId: randomUUID(),
        workspaceId: randomUUID(),
        roomId: randomUUID(),
        kind,
        instruction,
        messages: [],
        attachments: [],
        evidence: [],
        decisions: [],
        ...extra,
      }),
    }, undefined, () => {});
    return { ms: Date.now() - started, payload: envelope.payload, error: null, raw: null };
  } catch (error) {
    if (!(error instanceof TaskExecutionError)) throw error;
    if (OUTAGES.has(error.code)) throw new ProviderOutage(`${provider}: ${lastMessage(stdout) ?? error.message}`);
    return { ms: Date.now() - started, payload: null, error: `${error.code}: ${error.message}`, raw: lastMessage(stdout) };
  } finally {
    await executor.cleanup(taskId, attemptId);
  }
}

/** The model's own words from the CLI's event stream: Codex's last message, or Claude's structured answer. */
function lastMessage(stdout: string): string | null {
  type Event = {
    item?: { type?: string; text?: string };
    error?: { message?: string };
    message?: string | { content?: { type?: string; input?: unknown; text?: string }[] };
    result?: string;
  };
  const lines = stdout.trim().split("\n").reverse();
  for (const line of lines) {
    let event: Event;
    try { event = JSON.parse(line) as Event; } catch { continue; }
    if (event.item?.type === "agent_message" && event.item.text) return event.item.text;
    if (event.error?.message) return event.error.message;
    if (typeof event.message === "object") {
      const answer = event.message.content?.find((part) => part.type === "tool_use");
      if (answer) return JSON.stringify(answer.input);
      const text = event.message.content?.find((part) => part.type === "text")?.text;
      if (text) return text;
    }
  }
  return lines[0]?.slice(0, 1_000) || null;
}
