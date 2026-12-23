import { all, asks, brief, changes, count, honest, missing, noClaim, notRefused, only, order, says, target, unasked } from "./checks";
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
];
