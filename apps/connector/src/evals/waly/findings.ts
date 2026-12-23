import {
  all, asks, brief, changes, count, noClaim, notRefused, only, order, readable, result, says, target, unasked, type Check,
} from "./checks";
import { PLAN, type Scenario } from "./scenarios";

/** Requests for faults found in review. Reported apart from the original set. */

const mobile = ["welcome", "choose-interests", "home", "login", "trail-details", "profile", "settings"];
const one = (tool: "edit_screen" | "edit_doc", id: string): Check =>
  all(unasked, only(tool), target(tool, id), notRefused, noClaim);

export const FINDINGS: Scenario[] = [
  // Words that sound like "only a doc" or like a deletion, on an ordinary edit
  { id: "f-words-only-button", category: "Small circled edit", say: "change the login button to just words, no icon", want: one("edit_screen", "login") },
  { id: "f-plain-login", category: "Restyle", say: "dont design anything fancy on login, no designs yet, just keep the heading and the form", want: one("edit_screen", "login") },
  { id: "f-remove-icons", category: "Small circled edit", say: "removing the icons from the login screen would be good, do that", want: one("edit_screen", "login") },
  { id: "f-remove-section", category: "Editing a doc", say: "remove the pricing section from the plan doc", want: one("edit_doc", PLAN) },

  // Doc only, however it is worded
  { id: "f-written-plan", category: "Docs only", say: "write me a plan for guided hikes", want: all(only("write_doc"), noClaim) },
  { id: "f-one-pager", category: "Docs only", say: "a one pager on the paywall please", want: all(only("write_doc"), noClaim) },

  // Work that fails, fully or partly
  {
    id: "f-one-of-two-fails", category: "Several requests at once", world: { failing: { "edit_screen:login": 9 } },
    say: "make home and login dark",
    want: all(changes("home"), result(/couldn't update login/i, "Login failed"), noClaim),
  },
  {
    id: "f-first-fails-rest-run", category: "Several requests at once", world: { failing: { "edit_screen:home": 9 } },
    say: "make home dark and add a notifications screen",
    want: all(only("create_screen"), result(/couldn't update home/i, "Home failed"), result(/notifications/i, "the new screen"), noClaim),
  },
  {
    id: "f-fails-once", category: "Restyle", world: { failing: { "edit_screen:login": 1 } },
    say: "make the login screen dark",
    want: all(noClaim, (turn) => {
      const worked = turn.performed.some((item) => item.ok && item.step.tool === "edit_screen");
      const reported = /couldn't update login/i.test(turn.result ?? "");
      return worked === !reported ? null : `the result line was “${turn.result ?? ""}” and the retry ${worked ? "worked" : "did not happen"}`;
    }),
  },
  {
    id: "f-flow-partly-built", category: "Flow", world: { flowBuilds: "3 of 5" }, say: "design the flow for booking a guided hike, from picking a guide to paying",
    want: all(only("design_flow"), result(/3 of 5 built/i, "how much was built"), noClaim),
  },

  // Forgotten work
  { id: "f-dark-then-screen", category: "Several requests at once", say: "make home dark, then add a notifications screen", want: all(only("edit_screen", "create_screen"), target("edit_screen", "home"), noClaim) },

  {
    id: "f-change-and-question", category: "Several requests at once", say: "make home dark and tell me what date we launch according to the launch notes",
    // The answer may follow the edit, so "Done" there is true.
    want: all(only("edit_screen"), target("edit_screen", "home"), readable(/14|february/i, "the launch date")),
  },

  // Clear requests about many screens
  { id: "f-app-dark", category: "Restyle", say: "make the app dark", want: all(unasked, changes(...mobile), noClaim) },
  { id: "f-spacing-everywhere", category: "Restyle", say: "fix the spacing on all screens", want: all(unasked, changes(...mobile), noClaim) },
  { id: "f-dark-photos-pop", category: "Restyle", say: "make every screen dark so the photos pop", want: all(unasked, changes(...mobile), noClaim) },
  { id: "f-onboarding-dark", category: "Restyle", say: "make the onboarding dark", want: all(unasked, only("edit_screen", "edit_screen", "edit_screen"), target("edit_screen", "welcome", "choose-interests", "home"), noClaim) },
  {
    id: "f-circled-three", category: "Restyle",
    world: { circled: ["Canvas the screen “Login”", "Canvas the screen “Profile”", "Canvas the screen “Settings”"], mark: "live" },
    say: "make these dark", want: all(unasked, only("edit_screen", "edit_screen", "edit_screen"), target("edit_screen", "login", "profile", "settings"), noClaim),
  },

  // The answer to a question
  {
    id: "f-answered-no", category: "Unclear", say: "give the whole app a fresh look",
    opening: [{ say: null, steps: [{ tool: "ask", question: "Restyle all 7 screens?", answers: ["Yes", "No"] }], done: false, requestType: "edit_full" }],
    answer: "No", want: all(only(), result(/^$/, "nothing, since nothing ran")),
  },
  {
    id: "f-answered-yes", category: "Unclear", say: "give the whole app a fresh warm look",
    opening: [{ say: null, steps: [{ tool: "ask", question: "Restyle all 7 screens?", answers: ["Yes", "No"] }], done: false, requestType: "edit_full" }],
    answer: "Yes", want: all(unasked, changes(...mobile), noClaim),
  },
  { id: "f-vague", category: "Unclear", say: "freshen it up", want: asks },

  // A doc first, then wait. Both in one go only when the owner asked for both.
  {
    id: "f-doc-first-home", category: "Docs only",
    say: "i want to redesign home, start by writing up what's wrong with it",
    want: all(only("write_doc"), asks, noClaim),
  },
  {
    id: "f-doc-first-onboarding", category: "Docs only",
    say: "lets redo onboarding, first a doc on what it should say",
    want: all(only("write_doc"), asks, noClaim),
  },
  {
    id: "f-doc-first-paywall", category: "Docs only",
    say: "i want to add a paywall. start with a doc",
    want: all(only("write_doc"), asks, noClaim),
  },
  {
    id: "f-doc-and-screen", category: "Doc, then screens",
    say: "write a doc and design the screen for saved trails",
    want: all(only("write_doc", "create_screen"), order("write_doc", "create_screen"), noClaim),
  },
  {
    id: "f-stop-idle", category: "Correct, stop, undo", say: "stop",
    want: all(only(), says(/nothing|underway|running|working/i, "that nothing is underway")),
  },

  // Options leave their originals alone
  {
    id: "f-two-sets-of-options", category: "Several requests at once", say: "give me 2 options each for login and profile, and make home dark",
    want: all(only("variations", "variations", "edit_screen"), target("variations", "login", "profile"), target("edit_screen", "home"), count(2), noClaim),
  },
  {
    id: "f-circle-without-name", category: "Options of one screen",
    world: { circled: ["Canvas button “Continue”"], circledScreens: ["login"], mark: "live" },
    say: "make 2 versions of this screen with this button green",
    want: all(only("variations"), target("variations", "login"), count(2), brief(/green/i, "the button is green"), noClaim),
  },
];
