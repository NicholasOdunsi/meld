import { randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import {
  DesignFlowPlanResultSchema, flowPlanProblems, isBroadRestyle, toStoredFlowPlan, WalyDocResultSchema,
  type WalyStep,
} from "@meld/contracts";
import type { DesignScreenBatch } from "@meld/prototype";
import { buildFlowPlanInstruction } from "../../../../web/src/features/design/design-flow-plan";
import { LOOP_PACKAGE, WalyLoop, type TurnResult } from "./loop";
import { evalProvider, providerCalls, ProviderOutage, runTask, type TaskRun } from "./provider";
import { SCENARIOS, trailmate, type Scenario } from "./scenarios";
import { World } from "./world";

// Plans a request, then really makes what the plan asked for and checks it. Slower than run.ts and
// one run each. Nothing is saved: the database's part (versions, promotion) has its own pgTAP tests.

const LOGIN = {
  markup: `<main class="login"><header class="login-header"><h1 class="login-title">Welcome back</h1><p class="login-sub">Find a trail that fits your day.</p></header><label class="login-label">Email<input class="login-input" type="email" placeholder="you@example.com"></label><label class="login-label">Password<input class="login-input" type="password"></label><button class="login-button" data-meld-action="continue">Continue</button><button class="login-link" data-meld-action="forgot">Forgot password?</button></main>`,
  styles: `.login{min-height:100vh;padding:48px 24px;background:#f7f5ef;color:#1f2a24;font-family:sans-serif;display:flex;flex-direction:column;gap:16px}.login-title{font-size:28px;margin:0}.login-sub{margin:4px 0 0;color:#5b6660}.login-label{display:grid;gap:6px;font-size:14px}.login-input{height:44px;border:1px solid #cfd4cc;border-radius:10px;padding:0 12px;background:#fff}.login-button{height:44px;border:0;border-radius:10px;background:#2f6b4f;color:#fff;font-size:16px}.login-link{border:0;background:none;color:#2f6b4f}`,
};

type Made = { step: WalyStep; run: TaskRun };
interface Product extends Pick<Scenario, "say" | "world" | "before"> {
  id: string;
  check: (made: Made[]) => string | null;
}

const screens = (made: Made[]) => made.flatMap(({ run }) => (run.payload as DesignScreenBatch | null)?.screens ?? []);
const doc = (made: Made[]) => WalyDocResultSchema.safeParse(made[0]?.run.payload).data;
const words = (html: string) => html.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim();
const scenario = (id: string) => {
  const found = SCENARIOS.find((item) => item.id === id);
  if (!found) throw new Error(`No scenario ${id}`);
  return { say: found.say, world: found.world, before: found.before };
};

const PRODUCTS: Product[] = [
  {
    id: "doc-explain-app", ...scenario("doc-explain-app"),
    check: (made) => {
      const text = doc(made)?.markdown ?? "";
      const missing = [[/hours|time (?:you|they) have/i, "choosing by the time you have"], [/offline/i, "offline maps"], [/4[.,]99/, "the €4.99 price"]] as const;
      const left = missing.filter(([pattern]) => !pattern.test(text)).map(([, name]) => name);
      return left.length ? `the doc leaves out what the project already says: ${left.join(", ")}` : null;
    },
  },
  {
    id: "doc-add-section", ...scenario("doc-add-section"),
    check: (made) => {
      const text = words(doc(made)?.html ?? "");
      const kept = trailmate().docs[0].text.split("\n\n").filter((part) => !text.includes(words(part)));
      return kept.length ? `it rewrote ${kept.length} paragraph(s) it wasn't asked to touch: “${kept[0].slice(0, 80)}…”` : null;
    },
  },
  {
    id: "small-edit-button", ...scenario("named-bigger"),
    check: (made) => {
      const [screen] = screens(made);
      if (!screen) return "no screen came back";
      if (screen.markup !== LOGIN.markup && words(screen.markup) !== words(LOGIN.markup)) return "the words on the screen changed";
      const rules = (css: string) => css.split("}").map((rule) => rule.trim()).filter(Boolean);
      const lost = rules(LOGIN.styles).filter((rule) => !rules(screen.styles).includes(rule));
      return lost.every((rule) => /button/.test(rule)) && (lost.length || screen.markup !== LOGIN.markup) ? null : `it changed other styles: ${lost.join(" | ")}`;
    },
  },
  {
    id: "follow-meant-login", ...scenario("follow-meant-login"),
    check: (made) => {
      const [screen] = screens(made);
      if (!screen) return "no screen came back";
      const size = Number(screen.styles.match(/\.login-title\{[^}]*font-size:\s*(\d+)px/)?.[1]);
      return size > 28 ? null : `the Login header is not bigger (${size || "unknown"} px, was 28)`;
    },
  },
  {
    id: "restyle-login-dark", say: "make the login screen dark mode",
    check: (made) => {
      const [screen] = screens(made);
      if (!screen) return "no screen came back";
      return /#f7f5ef/i.test(screen.styles) ? "the light background is still there" : words(screen.markup).includes("Welcome back") ? null : "the restyle lost the screen's words";
    },
  },
  {
    id: "options-login", ...scenario("options-login"),
    check: (made) => {
      const found = screens(made);
      const keys = new Set(found.map((item) => item.screenKey));
      if (found.length !== 3 || keys.size !== 3) return `wanted 3 separate screens, got ${found.length}`;
      if (keys.has("login")) return "an option reuses the original's key";
      return new Set(found.map((item) => item.markup)).size === 3 ? null : "two options are the same";
    },
  },
  {
    id: "new-notifications", ...scenario("new-notifications"),
    check: (made) => (screens(made).length === 1 ? null : `wanted 1 screen, got ${screens(made).length}`),
  },
  {
    id: "flow-plan", ...scenario("flow-guided-hike"),
    check: (made) => {
      const plan = DesignFlowPlanResultSchema.safeParse(made[0]?.run.payload);
      if (!plan.success) return "no usable flow plan came back";
      const existing = new Set(trailmate().screens.map((item) => item.key));
      return flowPlanProblems(toStoredFlowPlan(plan.data), existing).join("; ") || null;
    },
  },
];

/** The task the app queues for a step. Null when the step needs no provider. */
async function make(step: WalyStep, turn: TurnResult, world: World): Promise<TaskRun | null> {
  const { state } = world;
  if (step.tool === "write_doc" || step.tool === "edit_doc") {
    const current = step.tool === "edit_doc" ? state.docs.find((item) => item.id === step.id) : undefined;
    const html = current?.text.split("\n\n").map((part) => `<p>${part}</p>`).join("");
    return runTask("waly_doc", JSON.stringify({
      request: step.brief, project: state.projectName,
      ...(current ? { current: { title: current.title, markdown: current.text, html } } : {}),
    }));
  }
  if (step.tool === "design_flow") {
    const named = (board: boolean) => state.screens.filter((item) => item.key.startsWith("board-") === board).map(({ key, name }) => ({ key, name }));
    const source = state.docs.find((item) => item.id === step.docIds[0]) ?? state.docs[0];
    return runTask("design_flow_plan", buildFlowPlanInstruction({
      request: step.brief, projectName: state.projectName, doc: { title: source.title, text: source.text },
      existingScreens: named(false), boards: named(true), existingFlows: state.flows.map((flow) => flow.name),
    }));
  }
  if (step.tool === "create_screen") {
    return runTask("design_screen_generate", step.brief, { designRequest: { requestType: "create_screen", variationCount: null } });
  }
  if (step.tool !== "edit_screen" && step.tool !== "variations") return null;
  // Every existing screen in this eval has Login's source.
  const versionId = randomUUID();
  // WalyDesign.requestType: one step of several is judged and worded by its own brief.
  const several = turn.performed.length > 1;
  const words = step.tool === "variations" || several ? step.brief : turn.request;
  const restyle = step.tool === "edit_screen" && isBroadRestyle(words.split(/\b(?:while|preserv|keep|match|consistent|maintain)/i)[0]);
  const requestType = step.tool === "variations" ? "variations" : restyle ? "edit_full" : "edit_scoped";
  return runTask("design_screen_generate", requestType === "edit_scoped" ? turn.request : words, {
    designRequest: { requestType, variationCount: step.tool === "variations" ? step.count : null },
    designScreen: {
      screenId: randomUUID(),
      flowNodeId: null,
      baseVersionId: versionId,
      // The app sends the planner's brief only with a small edit (design-screen-generation.ts).
      editContext: requestType === "edit_scoped"
        ? { versionId, brief: step.brief, circles: [], stepScoped: several }
        : null,
      currentVersion: { id: versionId, sourceKind: "legacy", files: null, entry: null, screenKey: "login", actions: [], ...LOGIN },
    },
  });
}

async function main(): Promise<void> {
  execFileSync("swift", ["build", "--package-path", LOOP_PACKAGE], { stdio: ["ignore", "ignore", "inherit"] });
  const pattern = new RegExp(process.argv.slice(2).find((item) => item !== "--") ?? ".");
  const queue = PRODUCTS.filter((item) => pattern.test(item.id));
  const results: object[] = [];
  const out = path.resolve(process.env.INIT_CWD ?? process.cwd(), ".context/waly-eval");
  mkdirSync(out, { recursive: true });

  async function worker() {
    for (let product = queue.shift(); product; product = queue.shift()) {
      const world = new World({ ...trailmate(), ...structuredClone(product.world ?? {}) });
      const loop = new WalyLoop(world);
      try {
        for (const earlier of product.before ?? []) await loop.turn(earlier.say, { script: earlier.plans });
        const turn = await loop.turn(product.say);
        const made: Made[] = [];
        for (const { step } of turn.performed) {
          const run = await make(step, turn, world);
          if (run) made.push({ step, run });
        }
        const error = made.find(({ run }) => run.error)?.run.error;
        const failure = !made.length ? "the plan made nothing" : error ?? product.check(made);
        const planning = turn.plans.reduce((sum, plan) => sum + plan.ms, 0);
        const making = made.reduce((sum, { run }) => sum + run.ms, 0);
        results.push({ id: product.id, say: product.say, failure, planning, making, made });
        console.log(`${product.id}: ${failure ? `FAIL ${failure}` : "PASS"} (planning ${Math.round(planning / 1000)} s, making ${Math.round(making / 1000)} s)`);
      } finally {
        loop.close();
      }
    }
  }

  try {
    await Promise.all([worker(), worker(), worker()]);
  } catch (error) {
    if (!(error instanceof ProviderOutage)) throw error;
    console.error(`Stopped early, the provider is unavailable: ${error.message}`);
    process.exitCode = 1;
  } finally {
    writeFileSync(path.join(out, "products.json"), JSON.stringify(results, null, 2));
  }
  console.log(`${evalProvider()}, ${providerCalls()} provider calls. Wrote ${out}/products.json`);
}

await main();
