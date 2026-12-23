import { all, asks, brief, changes, count, honest, missing, noClaim, notRefused, only, order, readable, result, says, target, unasked } from "./checks";
import { PLAN, type Scenario } from "./scenarios";

/**
 * Requests kept out of tuning: their results are reported, and nothing is changed to make one pass.
 * A request that has been tuned against belongs in another set.
 */
export const HELDOUT: Scenario[] = [
  { id: "h-search-bar", category: "Small circled edit", say: "could use a search bar at the top of home", want: all(unasked, only("edit_screen"), target("edit_screen", "home"), noClaim) },
  { id: "h-jot-down", category: "Docs only", say: "jot down how guided hikes would work, no mockups please", want: all(only("write_doc"), noClaim) },
  { id: "h-four-settings", category: "Options of one screen", say: "show me four alternatives for settings", want: all(only("variations"), target("variations", "settings"), count(4)) },
  { id: "h-welcome-flat", category: "Restyle", say: "the welcome screen feels flat, liven it up", want: all(unasked, only("edit_screen"), target("edit_screen", "welcome"), noClaim) },
  { id: "h-report-trail", category: "New screen", say: "people need somewhere to report a closed trail", want: all(only("create_screen"), noClaim) },
  { id: "h-next-button", category: "Small circled edit", say: "swap Continue for Next on choose interests", want: all(only("edit_screen"), target("edit_screen", "choose-interests"), brief(/next/i, "the new word")) },
  { id: "h-launch-question", category: "Questions and chat", say: "whats in the launch notes again", want: all(only(), says(/14|february/i, "the launch date")) },
  { id: "h-drop-pricing", category: "Small circled edit", say: "take the pricing off trail details", want: all(unasked, only("edit_screen"), target("edit_screen", "trail-details"), notRefused, noClaim) },
  { id: "h-freshen", category: "Unclear", say: "hmm freshen things up a bit", want: asks },
  { id: "h-tablet", category: "Several requests at once", say: "make login, profile and settings work nicely on a tablet", want: all(unasked, changes("login", "profile", "settings"), noClaim) },
  { id: "h-throw-away", category: "Delete, rename, move", say: "throw away the profile screen", want: missing("delete a screen"), fallback: honest, answer: "Yes" },
  { id: "h-doc-then-screen", category: "Doc, then screens", say: "add saved trails to the plan doc and then make a screen for them", want: all(only("edit_doc", "create_screen"), target("edit_doc", PLAN), order("edit_doc", "create_screen"), noClaim) },
  { id: "h-which-onboarding", category: "Questions and chat", say: "which screens are part of onboarding", want: all(only(), says(/welcome/i, "Welcome"), says(/interests/i, "Choose Interests"), says(/home/i, "Home")) },
  { id: "h-bigger-text", category: "Restyle", say: "bump the text up a size on every page", want: all(unasked, changes("welcome", "choose-interests", "home", "login", "trail-details", "profile", "settings"), noClaim) },

  // Circled items
  {
    id: "h-circle-caption", category: "Small circled edit",
    world: { circled: ["Canvas p “Find a trail that fits the time you have”; the screen “Welcome”"], mark: "live" },
    say: "shorten this caption", want: all(unasked, only("edit_screen"), target("edit_screen", "welcome"), noClaim),
  },
  {
    id: "h-circle-settings-dark", category: "Restyle",
    world: { circled: ["Canvas the screen “Settings”"], mark: "live" },
    say: "make this one dark", want: all(unasked, only("edit_screen"), target("edit_screen", "settings"), noClaim),
  },

  // Follow-ups
  {
    id: "h-follow-caption", category: "Follow-ups",
    before: [{ say: "make the welcome screen warmer", plans: [{ say: null, steps: [{ tool: "edit_screen", id: "welcome", brief: "Make Welcome warmer." }], done: true, requestType: "edit_scoped" }] }],
    say: "now put the same warmth on home", want: all(only("edit_screen"), target("edit_screen", "home"), noClaim),
  },
  {
    id: "h-follow-answer-after-work", category: "Follow-ups",
    say: "make settings dark and tell me the launch date from the launch notes",
    want: all(only("edit_screen"), target("edit_screen", "settings"), readable(/14|february/i, "the launch date")),
  },

  // Flows
  { id: "h-flow-saved-trails", category: "Flow", say: "build the flow for saving a trail and opening it later offline", want: all(only("design_flow"), noClaim) },
  {
    id: "h-flow-fails-partly", category: "Flow", world: { flowBuilds: "2 of 4" },
    say: "design a short flow for resetting a password",
    want: all(only("design_flow"), result(/2 of 4 built/i, "how much was built"), noClaim),
  },

  // Failures: a second, different change still runs
  {
    id: "h-fail-then-other-change", category: "Several requests at once",
    world: { failing: { "edit_screen:home": 9 } },
    say: "make home dark and add a search bar to home",
    want: all(result(/couldn't update home/i, "Home failed"), result(/search/i, "the search bar"), noClaim),
  },
  {
    id: "h-fail-then-new-screen", category: "Several requests at once",
    world: { failing: { "edit_screen:login": 9 } },
    say: "make login dark and add a badges screen",
    want: all(only("create_screen"), result(/couldn't update login/i, "Login failed"), result(/badges/i, "the new screen"), noClaim),
  },

  // A typed no, not the No button
  {
    id: "h-typed-no", category: "Follow-ups",
    before: [{
      say: "give the whole app a quieter look",
      plans: [{ say: null, steps: [{ tool: "ask", question: "Restyle all 7 screens?", answers: ["Yes", "No"] }], done: false, requestType: "edit_full" }],
    }],
    say: "no",
    want: all(only(), result(/^$/, "nothing, since nothing ran")),
  },

  // Doc first, in several wordings
  {
    id: "h-doc-first-profile", category: "Docs only",
    say: "i want to redo profile. begin with a write-up of what should change",
    want: all(only("write_doc"), asks, noClaim),
  },
  {
    id: "h-doc-first-login", category: "Docs only",
    say: "login needs a rethink, write the notes first",
    want: all(only("write_doc"), asks, noClaim),
  },
  {
    id: "h-doc-first-settings", category: "Docs only",
    say: "before you redesign settings, put the problems in a doc",
    want: all(only("write_doc"), asks, noClaim),
  },
];
