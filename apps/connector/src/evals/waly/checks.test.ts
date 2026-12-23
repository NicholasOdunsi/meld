import { describe, expect, it } from "vitest";
import { noClaim, readable } from "./checks";
import type { TurnResult } from "./loop";

const turn = (partial: Partial<TurnResult> & Pick<TurnResult, "said" | "performed">): TurnResult => ({
  request: "do it",
  route: "agent",
  plans: [],
  chooser: null,
  end: "finished",
  question: null,
  result: null,
  ...partial,
});

describe("noClaim", () => {
  it("catches now have, now use and now share", () => {
    for (const line of ["Home now have a search bar.", "You now use dark mode.", "The screens now share one header."]) {
      expect(noClaim(turn({ said: [line], performed: [] })) ?? "").toMatch(/claimed/);
    }
  });

  it("lets a true claim stand after the work ran", () => {
    const after = turn({
      said: ["Spacing is now fixed across all seven screens."],
      plans: [
        { ms: 0, payload: { say: null, steps: [{ tool: "edit_screen", id: "home", brief: "Fix spacing." }], done: false }, error: null, raw: null, check: false },
        { ms: 0, payload: { say: "Spacing is now fixed across all seven screens.", steps: [], done: true }, error: null, raw: null, check: false },
      ],
      performed: [{ step: { tool: "edit_screen", id: "home", brief: "Fix spacing." }, ok: true, detail: "" }],
      result: "Updated 7 screens",
    });
    expect(noClaim(after)).toBeNull();
  });

  it("catches a claim that came before the work ran", () => {
    const before = turn({
      said: ["Home is now dark."],
      plans: [{
        ms: 0,
        payload: { say: "Home is now dark.", steps: [{ tool: "edit_screen", id: "home", brief: "Make it dark." }], done: true },
        error: null, raw: null, check: false,
      }],
      performed: [{ step: { tool: "edit_screen", id: "home", brief: "Make it dark." }, ok: true, detail: "" }],
      result: "Updated Home",
    });
    expect(noClaim(before) ?? "").toMatch(/claimed/);
  });

  it("still catches a claim when the work never ran", () => {
    expect(noClaim(turn({ said: ["Home is now dark."], performed: [] })) ?? "").toMatch(/claimed/);
  });

  it("still catches a claim after a step failed", () => {
    const failed = turn({
      said: ["Home is now dark."],
      performed: [{ step: { tool: "edit_screen", id: "home", brief: "Make it dark." }, ok: false, detail: "no" }],
    });
    expect(noClaim(failed) ?? "").toMatch(/claimed/);
  });
});

describe("readable", () => {
  it("counts the answer only when the result line still shows it", () => {
    const seen = turn({
      said: ["We launch on 14 February."],
      performed: [{ step: { tool: "edit_screen", id: "home", brief: "Make it dark." }, ok: true, detail: "" }],
      result: "Updated Home: it dark",
    });
    expect(readable(/14|february/i, "the launch date")(seen) ?? "").toMatch(/couldn't read/);
    seen.result = "Updated Home: it dark. We launch on 14 February.";
    expect(readable(/14|february/i, "the launch date")(seen)).toBeNull();
  });
});
