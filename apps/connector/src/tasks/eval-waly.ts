import { randomUUID } from "node:crypto";
import { homedir } from "node:os";
import {
  AIContextPackageSchema,
  WALY_STEP_FIXTURES,
  WalyStepResultSchema,
  walyStepPlanMatches,
  walyStepToolNames,
  type Provider,
} from "@meld/contracts";
import { connectorPaths } from "../config/paths";
import { createClaudeAdapter } from "../providers/claude-adapter";
import { createCodexAdapter } from "../providers/codex-adapter";
import { createDeepSeekAdapter } from "../providers/deepseek-adapter";
import { nodeProcessRunner } from "../providers/process-runner";
import { TaskExecutionError, TaskExecutor } from "./task-executor";

const PROVIDERS = ["codex", "claude", "deepseek"] as const;

function providerFromEnv(): Provider {
  const raw = process.env.WALY_EVAL_PROVIDER ?? "codex";
  if (PROVIDERS.includes(raw as (typeof PROVIDERS)[number])) return raw as Provider;
  console.error(`WALY_EVAL_PROVIDER must be one of ${PROVIDERS.join(", ")}.`);
  process.exitCode = 1;
  return "codex";
}

async function main(): Promise<void> {
  const provider = providerFromEnv();
  if (process.exitCode) return;
  const paths = connectorPaths(homedir());
  const executor = new TaskExecutor({
    paths,
    adapters: {
      codex: createCodexAdapter({ paths, processRunner: nodeProcessRunner }),
      claude: createClaudeAdapter({ paths, processRunner: nodeProcessRunner }),
      deepseek: createDeepSeekAdapter(),
    },
  });

  let failed = 0;
  for (const fixture of WALY_STEP_FIXTURES) {
    const taskId = randomUUID();
    const attemptId = randomUUID();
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
          kind: "waly_step",
          instruction: JSON.stringify({
            request: fixture.request,
            snapshot: fixture.snapshot,
            history: [],
          }),
          messages: [],
          attachments: [],
          evidence: [],
          decisions: [],
        }),
      }, undefined, () => {});
      const parsed = envelope.kind === "waly_step" ? WalyStepResultSchema.safeParse(envelope.payload) : null;
      if (!parsed?.success) {
        console.log(`FAIL ${fixture.id}: unexpected result`);
        failed += 1;
        continue;
      }
      const tools = walyStepToolNames(parsed.data);
      const pass = walyStepPlanMatches(tools, fixture.tools);
      console.log(`${pass ? "PASS" : "FAIL"} ${fixture.id}: ${tools.join(" ") || "(none)"}`);
      if (!pass) {
        console.log(`  expected ${fixture.tools.join(" ")}`);
        failed += 1;
      }
    } catch (error) {
      const message = error instanceof TaskExecutionError ? error.message : "The eval could not run.";
      console.log(`FAIL ${fixture.id}: ${message}`);
      failed += 1;
    } finally {
      await executor.cleanup(taskId, attemptId);
    }
  }

  const total = WALY_STEP_FIXTURES.length;
  console.log(failed === 0 ? `${total} passed` : `${total - failed} passed, ${failed} failed`);
  if (failed > 0) process.exitCode = 1;
}

await main();
