import { spawn } from "node:child_process";
import { createInterface } from "node:readline";
import { fileURLToPath } from "node:url";
import { WalyActionResultSchema, type WalyActionResult, type WalyStep } from "@meld/contracts";
import { walyStepInstruction } from "../../../../web/src/features/rooms/waly-step-instruction";
import { runTask, type TaskRun } from "./provider";
import type { Script } from "./scenarios";
import type { Performed, World } from "./world";

export const LOOP_PACKAGE = fileURLToPath(new URL("../../../../mac/Evals/WalyLoop", import.meta.url));

type StepRecord = { tool: string; ok: boolean; detail: string };

/** Everything one request led to: what was decided, what ran, and what the owner was told. */
export interface TurnResult {
  request: string;
  route: string;
  plans: (TaskRun & { check: boolean })[];
  /** Set only when the first plan failed, which is when the product asks the chooser. */
  chooser: { run: TaskRun; action: WalyActionResult | null } | null;
  performed: Performed[];
  said: string[];
  end: "finished" | "waiting" | "cancelled" | "taskFailed" | "routed" | "answerUnplanned";
  /** The typed or spoken reply was about something else, and went on as a request of its own. */
  newRequest?: boolean;
  question: string | null;
  /** The end-of-request line. Null when the app has nothing to say about the work. */
  result: string | null;
}

/** One project's Waly: the Swift loop process, which also holds its short memory. */
export class WalyLoop {
  private readonly child = spawn(`${LOOP_PACKAGE}/.build/debug/WalyLoop`, { stdio: ["pipe", "pipe", "inherit"] });
  private readonly lines = createInterface({ input: this.child.stdout })[Symbol.asyncIterator]();

  constructor(private readonly world: World) {}

  close() { this.child.stdin.end(); }

  private send(body: unknown) { this.child.stdin.write(`${JSON.stringify(body)}\n`); }

  private async next(): Promise<Record<string, unknown>> {
    const { value, done } = await this.lines.next();
    if (done) throw new Error("The Swift loop ended early.");
    return JSON.parse(value) as Record<string, unknown>;
  }

  /**
   * `script` plays recorded plans instead of asking the provider, to set up an earlier turn.
   * `opening` plays recorded plans first and then asks the provider, to start this turn a set way.
   * `answer` presses the button for a question Waly asks, once. `reply` types or speaks to it instead.
   */
  async turn(request: string, options: { script?: Script; opening?: Script; answer?: string; reply?: string } = {}): Promise<TurnResult> {
    const before = this.world.performed.length;
    const result: TurnResult = {
      request, route: "agent", plans: [], chooser: null, performed: [], said: [], end: "finished", question: null, result: null,
      newRequest: false,
    };
    const script = options.script ? [...options.script] : null;
    const opening = [...options.opening ?? []];
    const circled = this.world.circledScreens();
    let answer = options.answer;
    let reply = options.reply;
    this.send({ turn: { request, circled } });
    for (;;) {
      const message = await this.next();
      if (typeof message.route === "string") {
        result.route = message.route;
        if (message.route !== "agent") {
          result.end = "routed";
          break;
        }
      } else if (message.need === "snapshot") {
        this.send(this.world.snapshotInput());
      } else if (message.need === "perform") {
        this.send(this.world.perform(message.step as WalyStep));
      } else if (message.need === "plan") {
        if (script) {
          this.send({ plan: script.shift() ?? { say: null, steps: [], done: true } });
          continue;
        }
        const recorded = opening.shift();
        if (recorded) {
          this.send({ plan: recorded });
          continue;
        }
        const plan = await this.plan(message);
        result.plans.push(plan);
        this.send({ plan: plan.payload });
      } else {
        result.said.push(...message.said as string[]);
        if (message.end === "newRequest") {
          result.newRequest = true;
          // As the app does: a resumed request keeps what was pointed at, a new one takes the mouse as it is now.
          if (this.world.state.movedTo) this.world.state.pointed = this.world.state.movedTo;
          this.send({ turn: { request: options.reply, circled, isReply: true } });
          continue;
        }
        result.end = message.end as TurnResult["end"];
        result.question = message.question as string | undefined ?? null;
        result.result = message.result as string | null ?? null;
        if (result.end === "waiting" && answer) {
          this.send({ turn: { request, circled, resume: message.history as StepRecord[], answer } });
          answer = undefined;
          continue;
        }
        if (result.end === "waiting" && reply) {
          this.send({ turn: { request, circled, resume: message.history as StepRecord[], reply } });
          reply = undefined;
          continue;
        }
        break;
      }
    }
    if (result.end === "taskFailed") {
      result.chooser = await this.choose(request);
      this.act(result, result.chooser.action);
    }
    result.performed = this.world.performed.slice(before);
    return result;
  }

  private async plan(message: Record<string, unknown>): Promise<TaskRun & { check: boolean }> {
    const check = message.check as string | null;
    const instruction = walyStepInstruction({
      request: message.request as string,
      snapshot: message.snapshot as string,
      history: message.history as StepRecord[],
      check,
    });
    if (!instruction) return { ms: 0, payload: null, error: "The request was too long to plan.", raw: null, check: check != null };
    return { ...await runTask("waly_step", instruction), check: check != null };
  }

  /**
   * What WorkspaceScreen does with the chooser's one action. It knows only what is circled or open,
   * so options and screen edits need a circle, and everything it calls an answer goes to the chat.
   */
  private act(turn: TurnResult, choice: WalyActionResult | null) {
    const { state } = this.world;
    const { request } = turn;
    if (!choice || choice.action === "answer") {
      // Only this path still reaches WalyDevelopment.editPrompt, which starts a Build for the site's code.
      const site = /^\s*edit the website\b/i.test(request) || (state.previewRunning && /^\s*(?:make|change|edit|update|replace|move|remove|add|fix|set)\b/i.test(request));
      turn.said.push(site ? "[started a website Build]" : "[handed to the project chat]");
      return;
    }
    if (choice.confidence < 0.7) {
      turn.end = "waiting";
      turn.question = `Would you like me to do this? (${choice.action})`;
      return;
    }
    const title = choice.title ?? null;
    const circled = state.screens.find((screen) => state.circled.some((words) => words.includes(`“${screen.name}”`)));
    const needsCircle = (words: string) => { turn.end = "waiting"; turn.question = words; };
    switch (choice.action) {
      case "write_doc": this.world.perform({ tool: "write_doc", brief: request, title }); break;
      case "edit_doc":
        if (state.openDoc) this.world.perform({ tool: "edit_doc", id: state.openDoc, brief: request });
        else needsCircle("Open the draft you want me to edit in Docs, then try again.");
        break;
      case "create_screen": this.world.perform({ tool: "create_screen", brief: request, title }); break;
      case "create_flow": this.world.perform({ tool: "design_flow", brief: request, title, docIds: [], reuseKeys: [], endOn: null }); break;
      case "board": this.world.perform({ tool: "make_board", brief: choice.brief ?? request, title }); break;
      case "draw": this.world.perform({ tool: "draw", brief: request }); break;
      case "site_to_canvas": this.world.perform({ tool: "show_site" }); break;
      case "variations":
        if (circled) this.world.perform({ tool: "variations", id: circled.key, brief: request, count: choice.variationCount ?? 3 });
        else needsCircle("Circle the screen you want options for.");
        break;
      case "edit_screen":
        if (circled) this.world.perform({ tool: "edit_screen", id: circled.key, brief: request });
        else needsCircle("Circle one design screen on Canvas and tell me what to change.");
        break;
      case "edit_element":
        if (choice.edit) {
          const { kind, value = null, snippet = null, position = null } = choice.edit;
          this.world.perform({ tool: "edit_element", edit: { kind, value, snippet, position } });
        }
        break;
    }
  }

  /** The older one-action chooser, with the same one-line workspace context the app sends it. */
  async choose(request: string): Promise<NonNullable<TurnResult["chooser"]>> {
    const { state } = this.world;
    const title = state.docs.find((doc) => doc.id === state.openDoc)?.title;
    const pane = { docs: "Docs", canvas: "Canvas", browser: "Browser" } as const;
    const panes = state.panes.map((tool) => {
      const notes = [...(tool === "docs" && title ? [title] : []), ...(tool === state.focused ? ["focused"] : [])];
      return notes.length ? `${pane[tool]} (${notes.join(", ")})` : pane[tool];
    });
    const workspace = [
      ...(panes.length ? [`Open panes: ${panes.join(", ")}.`] : []),
      ...(state.circled.length ? [`Circled: ${state.circled.join("; ")}.`] : []),
    ].join(" ");
    const run = await runTask("waly_action", JSON.stringify({ message: request, workspace: workspace && `\n\nWorkspace: ${workspace}` }));
    const parsed = WalyActionResultSchema.safeParse(run.payload);
    return { run, action: parsed.success ? parsed.data : null };
  }
}
