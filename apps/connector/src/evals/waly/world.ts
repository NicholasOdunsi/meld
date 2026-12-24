import { randomUUID } from "node:crypto";
import type { WalyStep } from "@meld/contracts";

export interface WorldDoc { id: string; title: string; text: string }
export interface WorldScreen { key: string; name: string; formFactor: string; flow?: string }
export interface WorldState {
  projectName: string;
  panes: ("docs" | "canvas" | "browser")[];
  focused: "docs" | "canvas" | "browser" | null;
  openDoc: string | null;
  docs: WorldDoc[];
  screens: WorldScreen[];
  flows: { name: string; screens: string[] }[];
  linkedSite: string | null;
  previewRunning: boolean;
  /** What the circle says, in WalyCapture's words, such as `Canvas button “Continue”; the screen “Login”`. */
  circled: string[];
  /** What the circle caught: an element in a design screen or the live site, or one in a Build preview. */
  mark: "live" | "build" | null;
  /** What the mouse was on when the request was sent, and where it has moved to since. */
  pointed?: string;
  movedTo?: string;
  jobs: { title: string; tool: string }[];
  /** The screens a circle is on, when its words don't name them (a circle on one open screen). */
  circledScreens?: string[];
  /** Steps that fail on purpose: how many times, by `tool:id` or by tool. */
  failing?: Record<string, number>;
  /** A flow that only partly gets built, such as "3 of 5". */
  flowBuilds?: string;
}

export interface Performed { step: WalyStep; ok: boolean; detail: string }
interface Effect { effect: "ok" | "failed" | "looked" | "asked"; detail: string; name?: string; answers?: string[] }

/**
 * A made-up project. It answers each step the way WalyAgent.perform does (same refusals, same
 * notes) and pretends that queued work succeeded. products.ts covers what the work produces.
 */
export class World {
  readonly performed: Performed[] = [];

  constructor(readonly state: WorldState) {}

  snapshotInput() {
    const { state } = this;
    const open = state.docs.find((doc) => doc.id === state.openDoc);
    return {
      projectName: state.projectName,
      panes: state.panes.map((tool) => ({ tool, detail: tool === "docs" ? open?.title ?? null : null })),
      focused: state.focused,
      circled: this.circledWords(),
      pointed: state.pointed ?? null,
      docs: state.docs.map((doc) => ({ ...doc, isOpen: doc.id === state.openDoc })),
      screens: state.screens,
      flows: state.flows,
      linkedSite: state.linkedSite,
      previewRunning: state.previewRunning,
      jobs: state.jobs,
    };
  }

  circledScreens(): string[] {
    const { state } = this;
    return state.circledScreens
      ?? state.screens.filter((screen) => state.circled.some((words) => words.includes(`“${screen.name}”`))).map((screen) => screen.key);
  }

  /** As `WalyDesign.circleWords`: a circle whose words don't name its screen gets the name added. */
  private circledWords(): string[] {
    const { circled, circledScreens, screens } = this.state;
    const name = circledScreens?.length === 1 ? screens.find((screen) => screen.key === circledScreens[0])?.name : undefined;
    return circled.map((words) => (name && !words.includes("the screen “") ? `${words}; the screen “${name}”` : words));
  }

  perform(step: WalyStep): Effect {
    const effect = this.failure(step) ?? this.apply(step);
    this.performed.push({ step, ok: effect.effect !== "failed", detail: effect.detail });
    return effect;
  }

  private failure(step: WalyStep): Effect | null {
    const id = "id" in step ? step.id.toLowerCase() : "";
    const key = [`${step.tool}:${id}`, step.tool].find((item) => (this.state.failing?.[item] ?? 0) > 0);
    if (!key) return null;
    this.state.failing![key]! -= 1;
    const name = this.state.screens.find((screen) => screen.key === id)?.name;
    return { effect: "failed", detail: "The design couldn’t be started.", name };
  }

  private show(pane: "docs" | "canvas" | "browser") {
    if (!this.state.panes.includes(pane)) this.state.panes.push(pane);
  }

  private apply(step: WalyStep): Effect {
    const { state } = this;
    const doc = (id: string) => state.docs.find((item) => item.id === id.toLowerCase());
    const screen = (id: string) => state.screens.find((item) => item.key === id.toLowerCase());
    const ok = (detail: string, name = ""): Effect => ({ effect: "ok", detail, name });
    const failed = (detail: string): Effect => ({ effect: "failed", detail });
    // A finished step reports no detail of its own; WalyResultSummary.record states the outcome.
    const finished = (name = "") => ok("", name);

    switch (step.tool) {
      case "open":
        this.show(step.pane);
        return ok(`Opened ${step.pane}`);
      case "close":
        state.panes = state.panes.filter((pane) => pane !== step.pane);
        return ok(`Closed ${step.pane}`);
      case "focus": {
        const name = step.target === "doc" ? doc(step.id)?.title
          : step.target === "screen" ? screen(step.id)?.name
            : state.flows.find((flow) => flow.name.toLowerCase() === step.id.toLowerCase())?.name;
        if (!name) return failed(`Unknown ${step.target} ${step.id}.`);
        if (step.target === "doc") state.openDoc = step.id;
        this.show(step.target === "doc" ? "docs" : "canvas");
        return ok(`Opened ${name}`);
      }
      case "read_doc": {
        const found = doc(step.id);
        return found ? { effect: "looked", detail: found.text } : failed(`Unknown doc ${step.id}.`);
      }
      case "write_doc": {
        const written = { id: randomUUID(), title: step.title ?? "Untitled", text: step.brief };
        state.docs.push(written);
        state.openDoc = written.id;
        this.show("docs");
        return finished(written.title);
      }
      case "edit_doc": {
        const found = doc(step.id);
        if (!found) return failed(`Unknown doc ${step.id}.`);
        state.openDoc = found.id;
        this.show("docs");
        return finished(found.title);
      }
      case "create_screen": {
        const name = step.title ?? "Screen";
        state.screens.push({ key: slug(name), name, formFactor: "mobile" });
        this.show("canvas");
        return finished(name);
      }
      case "variations": {
        const source = screen(step.id);
        if (!source) return failed(`Unknown screen ${step.id}.`);
        for (let index = 1; index <= step.count; index += 1) {
          state.screens.push({ ...source, key: `${source.key}-option-${index}`, name: `${source.name} option ${index}` });
        }
        return finished(source.name);
      }
      case "design_flow": {
        const keys = new Set([...state.screens.map((item) => item.key), ...state.flows.flatMap((flow) => flow.screens)]);
        if (step.docIds.some((id) => !doc(id)) || [...step.reuseKeys, ...(step.endOn ? [step.endOn] : [])].some((key) => !keys.has(key))) {
          return failed("That flow names a doc or screen that isn't in the project.");
        }
        const name = step.title ?? "Flow";
        state.flows.push({ name, screens: [`${name} start`, `${name} end`] });
        this.show("canvas");
        return finished(state.flowBuilds ? `${name} (${state.flowBuilds} built)` : name);
      }
      case "edit_screen": {
        const found = screen(step.id);
        return found
          ? finished(found.name)
          : failed(`Unknown screen ${step.id}.`);
      }
      case "make_board":
        state.screens.push({ key: `board-${slug(step.title ?? "board")}`, name: step.title ?? "Board", formFactor: "desktop" });
        this.show("canvas");
        return finished(step.title ?? "");
      case "draw":
        this.show("canvas");
        return finished();
      case "edit_element":
        if (!state.mark) return failed("Circle the element to change.");
        // WalyElementEditor.applyLive takes only these four. WalyAgent makes any other change to a
        // design screen as an edit of that screen; a live page has none, so it fails.
        return state.mark === "build" || ["text", "color", "backgroundColor", "fontSize"].includes(step.edit.kind)
          || state.screens.some((item) => state.circled.some((words) => words.includes(`“${item.name}”`)))
          ? finished()
          : failed("That can't be changed directly.\nIf it is in a design screen, use edit_screen on that screen instead.");
      case "show_site":
        if (!state.linkedSite) return failed("Paste the project’s GitHub link first.");
        this.show("canvas");
        return ok(state.previewRunning ? "" : "The site isn't running yet.");
      case "ask":
        return { effect: "asked", detail: step.question, answers: step.answers };
      case "say":
        return ok(step.text);
    }
  }
}

function slug(name: string): string {
  return name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "screen";
}
