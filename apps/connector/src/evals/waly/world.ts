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
  jobs: { title: string; tool: string }[];
}

export interface Performed { step: WalyStep; ok: boolean; detail: string }
interface Effect { effect: "ok" | "failed" | "looked" | "asked"; detail: string; name?: string; answers?: string[] }

/**
 * A made-up project. It answers each step the way WalyAgent.perform does (same refusals, same
 * notes) and pretends that queued work succeeded. eval-products.ts covers what the work produces.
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
      circled: state.circled,
      docs: state.docs.map((doc) => ({ ...doc, isOpen: doc.id === state.openDoc })),
      screens: state.screens,
      flows: state.flows,
      linkedSite: state.linkedSite,
      previewRunning: state.previewRunning,
      jobs: state.jobs,
    };
  }

  perform(step: WalyStep): Effect {
    const effect = this.apply(step);
    this.performed.push({ step, ok: effect.effect !== "failed", detail: effect.detail });
    return effect;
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
    // A finished build reports whatever the bubble last said, which is its progress line.
    const progress = (action: string, timer: string, typical: string) =>
      `${action} ${timer}\nThis usually takes ${typical}. You can keep working.`;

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
        return ok(progress("Writing your doc…", "0:34", "under a minute"), written.title);
      }
      case "edit_doc": {
        const found = doc(step.id);
        if (!found) return failed(`Unknown doc ${step.id}.`);
        state.openDoc = found.id;
        this.show("docs");
        return ok(progress("Revising your doc…", "0:31", "under a minute"), found.title);
      }
      case "create_screen": {
        const name = step.title ?? "Screen";
        state.screens.push({ key: slug(name), name, formFactor: "mobile" });
        this.show("canvas");
        return ok(progress(`Designing ${name}…`, "3:12", "3–6 minutes"), name);
      }
      case "variations": {
        const source = screen(step.id);
        if (!source) return failed(`Unknown screen ${step.id}.`);
        for (let index = 1; index <= step.count; index += 1) {
          state.screens.push({ ...source, key: `${source.key}-option-${index}`, name: `${source.name} option ${index}` });
        }
        return ok("Done", source.name);
      }
      case "design_flow": {
        const keys = new Set([...state.screens.map((item) => item.key), ...state.flows.flatMap((flow) => flow.screens)]);
        if (step.docIds.some((id) => !doc(id)) || [...step.reuseKeys, ...(step.endOn ? [step.endOn] : [])].some((key) => !keys.has(key))) {
          return failed("That flow names a doc or screen that isn't in the project.");
        }
        const name = step.title ?? "Flow";
        state.flows.push({ name, screens: [`${name} start`, `${name} end`] });
        this.show("canvas");
        return ok(progress(`Designing 4 screens… (4 of 4 ready)`, "5:40", "3–6 minutes"), name);
      }
      case "edit_screen": {
        const found = screen(step.id);
        return found
          ? ok(progress(`Updating ${found.name}…`, "1:48", "3–6 minutes"), found.name)
          : failed(`Unknown screen ${step.id}.`);
      }
      case "make_board":
        state.screens.push({ key: `board-${slug(step.title ?? "board")}`, name: step.title ?? "Board", formFactor: "desktop" });
        this.show("canvas");
        return ok(progress(`Making ${step.title ?? "Board"}…`, "2:50", "3–6 minutes"), step.title ?? "");
      case "draw":
        this.show("canvas");
        return ok("Drawing on Canvas…");
      case "edit_element":
        if (!state.mark) return failed("Circle the element to change.");
        // WalyElementEditor.applyLive: a design screen or live page takes only these four.
        return state.mark === "build" || ["text", "color", "backgroundColor", "fontSize"].includes(step.edit.kind)
          ? ok("Done")
          : failed("No circled element to change.");
      case "show_site":
        if (!state.linkedSite) return failed("Paste the project’s GitHub link first.");
        this.show("canvas");
        return ok(state.previewRunning ? "Done" : "The site isn't running yet.");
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
