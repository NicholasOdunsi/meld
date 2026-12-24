import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { parseArgs } from "node:util";
import type { TurnResult } from "./loop";
import { LOOP_PACKAGE, WalyLoop } from "./loop";
import { evalProvider, providerCalls, ProviderOutage } from "./provider";
import { report, type Row } from "./report";
import { FINDINGS } from "./findings";
import { HELDOUT } from "./heldout";
import { REPLIES } from "./replies";
import { SCENARIOS, trailmate, type Scenario } from "./scenarios";
import { World } from "./world";

// Usage and what the numbers mean: README.md beside this file.
const { values } = parseArgs({
  args: process.argv.slice(2).filter((item) => item !== "--"),
  options: {
    runs: { type: "string", default: "2" },
    only: { type: "string" },
    /** core is the original set, whose scores compare across changes. findings and heldout are reported apart. */
    set: { type: "string", default: "core" },
    parallel: { type: "string", default: "3" },
    out: { type: "string", default: ".context/waly-eval" },
    chooser: { type: "boolean", default: false },
    /** Keep the results already in `out` and run only what is missing. */
    resume: { type: "boolean", default: false },
  },
});

async function play(scenario: Scenario, run: number): Promise<Row> {
  const world = new World({ ...trailmate(), ...structuredClone(scenario.world ?? {}) });
  const loop = new WalyLoop(world);
  try {
    for (const earlier of scenario.before ?? []) await loop.turn(earlier.say, { script: earlier.plans });
    if (values.chooser) {
      const { run: task, action } = await loop.choose(scenario.say);
      return { id: scenario.id, category: scenario.category, run, turn: null, chooser: { ms: task.ms, error: task.error, action }, failure: null, owned: null };
    }
    const turn: TurnResult = await loop.turn(scenario.say, {
      opening: scenario.opening, answer: scenario.answer, reply: scenario.reply,
    });
    return {
      id: scenario.id, category: scenario.category, run, turn, chooser: null,
      failure: scenario.want(turn),
      owned: scenario.fallback ? scenario.fallback(turn) : null,
    };
  } finally {
    loop.close();
  }
}

async function main(): Promise<void> {
  execFileSync("swift", ["build", "--package-path", LOOP_PACKAGE], { stdio: ["ignore", "ignore", "inherit"] });
  const pattern = values.only ? new RegExp(values.only, "i") : null;
  const sets: Record<string, Scenario[]> = { core: SCENARIOS, findings: FINDINGS, heldout: HELDOUT, replies: REPLIES };
  const scenarios = sets[values.set];
  if (!scenarios) throw new Error(`--set is one of ${Object.keys(sets).join(", ")}.`);
  const chosen = scenarios.filter((item) => !pattern || pattern.test(item.id) || pattern.test(item.category));
  // pnpm runs this from apps/connector; reports belong in the workspace's own scratch folder.
  const out = path.resolve(process.env.INIT_CWD ?? process.cwd(), values.out);
  const name = values.chooser ? "chooser" : values.set === "core" ? "planner" : values.set;
  const saved = path.join(out, `${name}.json`);
  const rows: Row[] = values.resume && existsSync(saved) ? JSON.parse(readFileSync(saved, "utf8")) as Row[] : [];
  // Kept turns are scored again, so a changed check needs no new provider calls.
  for (const row of rows) {
    const scenario = scenarios.find((item) => item.id === row.id);
    if (!scenario || !row.turn) continue;
    row.failure = scenario.want(row.turn);
    row.owned = scenario.fallback ? scenario.fallback(row.turn) : null;
  }
  const started = Date.now();
  mkdirSync(out, { recursive: true });
  // Saved after every request, so a stopped run keeps what it has and --resume carries on.
  const save = () => writeFileSync(saved, JSON.stringify(rows, null, 2));
  let outage: string | null = null;

  async function each(jobs: { scenario: Scenario; run: number }[]) {
    const queue = jobs.filter(({ scenario, run }) => !rows.some((row) => row.id === scenario.id && row.run === run));
    await Promise.all(Array.from({ length: Number(values.parallel) }, async () => {
      for (let job = queue.shift(); job && !outage; job = queue.shift()) {
        const row = await play(job.scenario, job.run).catch((error: unknown) => {
          if (!(error instanceof ProviderOutage)) throw error;
          outage = error.message;
        });
        if (!row) return;
        rows.push(row);
        save();
        const mark = row.chooser ? row.chooser.action?.action ?? row.chooser.error : row.failure ? `FAIL ${row.failure}` : "PASS";
        console.log(`${job.scenario.id} #${job.run}: ${mark}`);
      }
    }));
  }

  const runs = Number(values.runs);
  await each(Array.from({ length: runs }, (_, index) => chosen.map((scenario) => ({ scenario, run: index + 1 }))).flat());
  // A tie-break for requests whose runs disagree.
  const split = chosen.filter((scenario) => {
    const mine = rows.filter((row) => row.id === scenario.id && row.turn);
    return new Set(mine.map((row) => row.failure === null)).size > 1;
  });
  if (split.length && !outage) await each(split.map((scenario) => ({ scenario, run: runs + 1 })));

  save(); // Kept rows are scored again even when nothing new ran.
  const text = report(rows, { provider: evalProvider(), calls: providerCalls(), minutes: (Date.now() - started) / 60_000, outage });
  writeFileSync(path.join(out, `${name}.md`), text);
  console.log(`\n${text}\nWrote ${out}/${name}.json and ${name}.md`);
  if (outage) process.exitCode = 1;
}

await main();
