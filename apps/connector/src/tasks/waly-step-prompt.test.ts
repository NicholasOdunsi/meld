import { describe, expect, it } from "vitest";
import { WALY_STEP_FIXTURES, WALY_STEP_TOOLS, WalyStepResultSchema } from "@meld/contracts";
import { WALY_STEP_RESPONSE_SCHEMA, WALY_STEP_SYSTEM_PROMPT } from "./waly-step-prompt";

describe("waly step prompt", () => {
  it("states the rules and describes tools without a phrase list", () => {
    const prompt = WALY_STEP_SYSTEM_PROMPT;
    expect(prompt).toContain("Follow the project's plan doc.");
    expect(prompt).toContain("Reuse existing screens.");
    expect(prompt).toContain("Boards are not app screens.");
    expect(prompt).toContain("Every part the owner asked for becomes at least one step.");
    expect(prompt).toContain("Never replace a requested action with focus or open.");
    expect(prompt).toContain("Running jobs listed in the snapshot are already happening.");
    expect(prompt).toContain("When check is present, do only what it asks.");
    expect(prompt).toContain("return only the steps that are still missing");
    expect(prompt).toContain("Prefer acting over asking, except when the request type is unclear");
    expect(prompt).toContain("Ask only when the request is truly ambiguous or its type is unclear.");
    expect(prompt).toContain("a PRD, spec, brief, one-pager or written plan is a doc");
    expect(prompt).toContain("requestType");
    expect(prompt).toContain("create_screen and make_board are create_screen");
    expect(prompt).toContain("show_site, draw, and plain answers are answer");
    expect(prompt).toContain("plan the doc step first, then the screens");
    expect(prompt).toContain("When the owner asks for a doc first");
    expect(prompt).toContain("ask whether to go on");
    expect(prompt).toContain("Do both in one go");
    expect(prompt).toContain("nothing is underway");
    expect(prompt).toContain("One request may mix kinds");
    expect(prompt).toContain("A request for options leaves the original alone");
    expect(prompt).toContain("What no tool does.");
    expect(prompt).toContain("an element followed by the screen it is on is one target");
    expect(prompt).toContain("do not ask them to confirm it");
    expect(prompt).toContain("Keep say to one short sentence in the owner's language");
    expect(prompt).toContain("Do not use tools");
    expect(prompt).not.toContain("show our colours and fonts on canvas");
    for (const tool of WALY_STEP_TOOLS) {
      expect(prompt).toContain(tool);
    }
  });

  it("tells the planner what the app does with its words and buttons", () => {
    const prompt = WALY_STEP_SYSTEM_PROMPT;
    expect(prompt).toContain("The plan's own say is not shown when a step changes something");
    expect(prompt).toContain('the answers are "Yes" and "No"');
    expect(prompt).toContain('Only when the snapshot has a "Long answers:" line');
    expect(prompt).toContain("Never say a change is made or under way unless");
    expect(prompt).toContain("requestType describes the steps of this plan, not the whole request");
  });

  it("quotes no eval request with its answer", () => {
    for (const quoted of [
      "give me 2 options for profile", "explaining the app", "make it better", "the missing number",
      "start by writing up what's wrong with it", "first a doc on what it should say", "start with a doc",
      "Nothing is running right now, so there's nothing to stop.",
    ]) {
      expect(WALY_STEP_SYSTEM_PROMPT).not.toContain(quoted);
    }
  });

  it("lists every tool in the response schema and accepts the recorded plans", () => {
    expect(WALY_STEP_RESPONSE_SCHEMA.additionalProperties).toBe(false);
    expect(WALY_STEP_RESPONSE_SCHEMA.required).toEqual(["say", "steps", "done", "requestType"]);
    const branches = WALY_STEP_RESPONSE_SCHEMA.properties.steps.items.anyOf;
    const tools = branches.map((branch) => branch.properties.tool.enum[0]);
    expect(tools).toEqual([...WALY_STEP_TOOLS]);
    for (const branch of branches) {
      expect(branch.additionalProperties).toBe(false);
      expect(branch.required[0]).toBe("tool");
    }
    for (const fixture of WALY_STEP_FIXTURES) {
      expect(WalyStepResultSchema.parse(fixture.output).done).toBe(true);
    }
  });
});
