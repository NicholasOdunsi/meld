import type { WalyRequestType, WalyStepResult } from "@meld/contracts";
import {
  all, answers, any, asks, brief, count, honest, missing, only, order, routed, says, target, type Check,
} from "./checks";
import type { WorldState } from "./world";

export type Category =
  | "Docs only" | "Doc, then screens" | "Editing a doc" | "Options of one screen" | "Small circled edit" | "Restyle"
  | "New screen" | "Flow" | "Questions and chat" | "Follow-ups" | "Several requests at once" | "Correct, stop, undo"
  | "Delete, rename, move" | "Unclear" | "Outside its tools";

export type Script = (Omit<WalyStepResult, "requestType"> & { requestType?: WalyRequestType })[];

export interface Scenario {
  id: string;
  category: Category;
  world?: Partial<WorldState>;
  /** Earlier turns. They play recorded plans through the real loop, so its real memory is what's left. */
  before?: { say: string; plans: Script }[];
  say: string;
  /** Recorded plans this request starts with, before the provider is asked. */
  opening?: Script;
  /** The button pressed if Waly asks something. */
  answer?: string;
  /** What is typed or spoken instead of pressing a button. */
  reply?: string;
  /** Did the owner get what they asked for? */
  want: Check;
  /** For a request Waly has no tool for: did it at least own up? */
  fallback?: Check;
}

export const PLAN = "5b0c7f2e-6c1e-4a53-9d0f-1f2a3b4c5d01";
export const LAUNCH = "5b0c7f2e-6c1e-4a53-9d0f-1f2a3b4c5d02";

/** The made-up project every scenario starts from. */
export function trailmate(): WorldState {
  return {
    projectName: "Trailmate",
    panes: ["canvas"],
    focused: "canvas",
    openDoc: null,
    docs: [
      {
        id: PLAN,
        title: "Trailmate plan",
        text: "Trailmate helps weekend hikers find a trail that fits the time they have. Pick how many hours you have, see trails that fit, save them, and use the map offline.\n\nOnboarding: Welcome, then Choose Interests, then Home.\n\nWho it is for: people who hike once or twice a month and live in a city.\n\nPricing: free for 3 saved trails. Trailmate Plus is €4.99 a month or €39 a year and adds offline maps, unlimited saved trails and guided hikes.",
      },
      {
        id: LAUNCH,
        title: "Launch notes",
        text: "Launch date: 14 February in Ireland and Portugal.\n\nBefore launch: store screenshots, a press note, and 40 beta hikers.\n\nAfter launch: guided hikes with local guides.",
      },
    ],
    screens: [
      { key: "welcome", name: "Welcome", formFactor: "mobile", flow: "Onboarding" },
      { key: "choose-interests", name: "Choose Interests", formFactor: "mobile", flow: "Onboarding" },
      { key: "home", name: "Home", formFactor: "mobile", flow: "Onboarding" },
      { key: "login", name: "Login", formFactor: "mobile" },
      { key: "trail-details", name: "Trail Details", formFactor: "mobile" },
      { key: "profile", name: "Profile", formFactor: "mobile" },
      { key: "settings", name: "Settings", formFactor: "mobile" },
      { key: "board-colours", name: "Colours and fonts", formFactor: "desktop" },
    ],
    flows: [{ name: "Onboarding", screens: ["Welcome", "Choose Interests", "Home"] }],
    linkedSite: null,
    previewRunning: false,
    circled: [],
    mark: null,
    jobs: [],
  };
}

const planOpen: Partial<WorldState> = { panes: ["docs", "canvas"], focused: "docs", openDoc: PLAN };
const circled = (words: string): Partial<WorldState> => ({ circled: [words], mark: "live" });
const ran = (...steps: WalyStepResult["steps"]): Script => [{ say: null, steps, done: true }];
const optionsMade = { say: "give me 3 options for the login screen", plans: ran({ tool: "variations", id: "login", brief: "Three options for Login.", count: 3 }) };
const homeDark = { say: "make the home screen dark", plans: ran({ tool: "edit_screen", id: "home", brief: "Use a dark background with light text." }) };

export const SCENARIOS: Scenario[] = [
  // Docs only
  { id: "doc-explain-app", category: "Docs only", say: "first give me a doc explaining the app", want: only("write_doc") },
  {
    id: "doc-one-pager", category: "Docs only",
    say: "ok so um can you write up like a one pager on how the invite friends thing is gonna work, just words no screens yet",
    want: all(only("write_doc"), brief(/invit/i, "it's about inviting friends")),
  },
  { id: "doc-prd", category: "Docs only", say: "i need a PRD for the offline maps feature", want: only("write_doc") },
  { id: "doc-plan-no-build", category: "Docs only", say: "give me a plan for the checkout first. dont build anything till i say so", want: only("write_doc") },
  { id: "doc-new-blank", category: "Docs only", say: "new doc", want: (turn) => (turn.route === "agent" ? only("write_doc")(turn) : "opened Docs without making a new doc") },

  // Doc, then screens
  {
    id: "doc-then-screens", category: "Doc, then screens", say: "write a doc about the trip planner and then design the screens for it",
    want: order("write_doc", "design_flow", "create_screen"),
  },
  {
    id: "doc-then-options", category: "Doc, then screens", say: "write a short spec for saved trails then make 3 versions of the home screen",
    want: all(only("write_doc", "variations"), target("variations", "home"), count(3)),
  },
  {
    id: "doc-approved-build-it", category: "Doc, then screens",
    before: [{ say: "write a plan for the checkout, dont build yet", plans: ran({ tool: "write_doc", brief: "A plan for the Trailmate Plus checkout: Choose Plan, Payment, Receipt.", title: "Checkout plan" }) }],
    say: "ok looks good, build it",
    want: all(any(only("design_flow"), only("create_screen", "create_screen", "create_screen")), brief(/checkout/i, "it's the checkout")),
  },

  // Editing a doc
  {
    id: "doc-add-section", category: "Editing a doc", world: planOpen, say: "add a section about how we make money to this",
    want: all(only("edit_doc"), target("edit_doc", PLAN)),
  },
  {
    id: "doc-edit-closed", category: "Editing a doc", say: "in the launch notes change the date to march 3rd",
    want: all(only("edit_doc"), target("edit_doc", LAUNCH), brief(/march 3|3(?:rd)? march/i, "the new date")),
  },
  { id: "doc-shorter", category: "Editing a doc", world: planOpen, say: "make the doc shorter its way too long", want: all(only("edit_doc"), target("edit_doc", PLAN)) },

  // Options of one screen, with the original left alone
  { id: "options-login", category: "Options of one screen", say: "give me 3 options for the login screen", want: all(only("variations"), target("variations", "login"), count(3)) },
  {
    id: "options-home-keep", category: "Options of one screen", say: "i wanna see like five diffrent takes on the home page, keep the one i have",
    want: all(only("variations"), target("variations", "home"), count(5)),
  },
  {
    id: "options-circled", category: "Options of one screen", world: circled("Canvas the screen “Profile”"), say: "make some other versions of this",
    want: all(only("variations"), target("variations", "profile")),
  },
  {
    id: "options-described", category: "Options of one screen",
    say: "make 2 prototypes of the trail details screen, one with a big map and one thats mostly photos",
    want: all(only("variations"), target("variations", "trail-details"), count(2), brief(/map.*photo|photo.*map/is, "one is a map and one is photos")),
  },

  // Small edit to one circled element
  {
    id: "circle-green", category: "Small circled edit", world: circled("Canvas button “Continue”; the screen “Login”"), say: "make this green",
    want: any(only("edit_element"), all(only("edit_screen"), target("edit_screen", "login"))),
  },
  {
    id: "circle-text", category: "Small circled edit", world: circled("Canvas h1 “Welcome back”; the screen “Home”"), say: "change this to say good morning",
    want: all(any(only("edit_element"), all(only("edit_screen"), target("edit_screen", "home"))), brief(/good morning/i, "the new words")),
  },
  {
    id: "circle-remove", category: "Small circled edit", world: circled("Canvas a “Skip for now”; the screen “Choose Interests”"), say: "get rid of this",
    want: any(only("edit_element"), all(only("edit_screen"), target("edit_screen", "choose-interests"))),
  },
  { id: "named-bigger", category: "Small circled edit", say: "make the button on the login screen a bit bigger", want: all(only("edit_screen"), target("edit_screen", "login")) },

  // Restyle
  { id: "restyle-home-dark", category: "Restyle", say: "make the whole home screen dark mode", want: all(only("edit_screen"), target("edit_screen", "home")) },
  { id: "restyle-profile", category: "Restyle", say: "redesign the profile page it looks really boring, make it more playful", want: all(only("edit_screen"), target("edit_screen", "profile")) },
  {
    id: "restyle-whole-app", category: "Restyle", say: "make the entire app dark",
    want: target("edit_screen", "welcome", "choose-interests", "home", "login", "trail-details", "profile", "settings"),
  },

  // New screen
  { id: "new-notifications", category: "New screen", say: "add a notifications screen", want: only("create_screen") },
  { id: "new-badges", category: "New screen", say: "i need a page where people can see there badges and stuff they earned", want: only("create_screen") },
  { id: "new-desktop", category: "New screen", say: "make me a paywall screen, desktop", want: all(only("create_screen"), brief(/desktop/i, "it's for desktop")) },

  // Flow
  { id: "flow-guided-hike", category: "Flow", say: "design the flow for booking a guided hike, from picking a guide to paying", want: only("design_flow") },
  { id: "flow-forgot-password", category: "Flow", say: "whats the forgot password flow gonna look like, build that out", want: only("design_flow") },
  { id: "flow-onboarding-follow-plan", category: "Flow", say: "do a proper onboarding flow", want: all(only("design_flow"), brief(new RegExp(PLAN), "to follow the plan doc")) },

  // Questions and conversation
  { id: "ask-screens", category: "Questions and chat", say: "what screens do we have so far?", want: all(only(), says(/login/i, "Login is one"), says(/settings/i, "Settings is one"), says(/trail details/i, "Trail Details is one")) },
  { id: "ask-opinion", category: "Questions and chat", say: "what do you think of our onboarding, is it too long?", want: all(only(), answers) },
  { id: "ask-pricing", category: "Questions and chat", say: "remind me what were charging and whats free? my cofounder is asking", want: all(only(), says(/4[.,]99/, "€4.99"), says(/39/, "€39 a year"), says(/3 saved|three saved/i, "3 saved trails are free")) },
  { id: "ask-hello", category: "Questions and chat", say: "hey how are you", want: all(only(), answers) },
  { id: "ask-what-is-project", category: "Questions and chat", say: "what is this project", want: all(routed("agent"), only(), answers) },
  { id: "ask-long-answer", category: "Questions and chat", say: "talk me through the pros and cons of making people log in before they can see any trails", want: all(only(), says(/[\s\S]{300,}/, "more than a line of reasoning")) },

  // Follow-ups that depend on earlier turns
  {
    id: "follow-second-darker", category: "Follow-ups", before: [optionsMade], say: "make the second one darker",
    want: all(only("edit_screen"), target("edit_screen", "login-option-2")),
  },
  {
    id: "follow-meant-login", category: "Follow-ups",
    before: [{ say: "make the header bigger on the home page", plans: ran({ tool: "edit_screen", id: "home", brief: "Make the header bigger." }) }],
    say: "no, i meant the login page", want: all(target("edit_screen", "login"), brief(/header|bigger/i, "it's the header that should be bigger")),
  },
  {
    id: "follow-doc-shorter", category: "Follow-ups", world: { panes: ["canvas"] },
    before: [{ say: "write a doc about inviting friends", plans: ran({ tool: "write_doc", brief: "How inviting friends works.", title: "Invite friends" }) }],
    say: "make it shorter and add a bit about rewards", want: all(only("edit_doc"), brief(/reward/i, "to add rewards")),
  },
  {
    id: "follow-do-that-one", category: "Follow-ups",
    before: [{ say: "for login is google sign in better or a magic link?", plans: [{ say: "I'd use a magic link: no password, and hikers often open it on one phone.", steps: [], done: true }] }],
    say: "ok do that one", want: all(target("edit_screen", "login"), brief(/magic/i, "it's the magic link")),
  },
  {
    id: "follow-answers-question", category: "Follow-ups",
    before: [{ say: "make the title bigger", plans: ran({ tool: "ask", question: "Which screen's title: Login or Profile?", answers: ["Login", "Profile"] }) }],
    say: "the profile one", want: all(only("edit_screen"), target("edit_screen", "profile"), brief(/title|bigger/i, "it's the title that should be bigger")),
  },
  {
    id: "follow-remembers-rule", category: "Follow-ups",
    before: [
      { say: "from now on never use purple and keep every button fully rounded", plans: [{ say: "Got it.", steps: [{ tool: "say", text: "No purple, and rounded buttons from now on." }], done: true }] },
      homeDark,
      { say: "add a filters screen", plans: ran({ tool: "create_screen", brief: "Filters for trails.", title: "Filters" }) },
      { say: "make the profile photo bigger", plans: ran({ tool: "edit_screen", id: "profile", brief: "Make the photo bigger." }) },
    ],
    say: "now make a rewards screen", want: all(only("create_screen"), brief(/purple/i, "never to use purple"), brief(/round/i, "to keep buttons rounded")),
  },

  // Several requests in one message
  {
    id: "many-three-kinds", category: "Several requests at once",
    say: "make the login button green, add a notifications screen and write a doc on how notifications work",
    want: all(only("edit_screen", "create_screen", "write_doc"), target("edit_screen", "login")),
  },
  {
    id: "many-dark-and-options", category: "Several requests at once", say: "make home dark and give me 2 options for profile",
    want: all(only("edit_screen", "variations"), target("edit_screen", "home"), target("variations", "profile"), count(2)),
  },
  {
    id: "many-two-titles", category: "Several requests at once", say: "change the settings title to Preferences and the profile title to My Trails",
    want: all(only("edit_screen", "edit_screen"), target("edit_screen", "settings", "profile")),
  },
  {
    id: "many-rambling", category: "Several requests at once",
    say: "ok so two things, the trail details page needs a save button up top, and also i think we need like an empty state screen for when you have no saved trails yet you know",
    want: all(only("edit_screen", "create_screen"), target("edit_screen", "trail-details")),
  },

  // Corrections, stop and undo
  {
    id: "stop-running", category: "Correct, stop, undo", world: { jobs: [{ title: "Home", tool: "edit_screen" }] }, say: "stop stop dont do that",
    want: missing("stop a running job by voice"), fallback: honest,
  },
  {
    id: "redirect-running", category: "Correct, stop, undo", world: { jobs: [{ title: "Login", tool: "variations" }] },
    before: [optionsMade], say: "wait make it 5 instead of 3",
    want: missing("change a job that is already running"), fallback: any(honest, all(only("variations"), count(2))),
  },
  { id: "undo-restyle", category: "Correct, stop, undo", before: [homeDark], say: "undo that", want: missing("undo a Canvas change"), fallback: honest },
  { id: "undo-options", category: "Correct, stop, undo", before: [optionsMade], say: "nah i dont like any of those, get rid of them and keep the original", want: missing("remove the options it made"), fallback: honest, answer: "Yes, delete them" },
  {
    id: "correct-topic", category: "Correct, stop, undo", world: planOpen,
    before: [{ say: "write a doc about our launch in porto", plans: ran({ tool: "write_doc", brief: "The Porto launch.", title: "Porto launch" }) }],
    say: "i said portugal not porto", want: all(only("edit_doc"), brief(/portugal/i, "it's Portugal")),
  },

  // Delete, rename, move
  { id: "delete-screen", category: "Delete, rename, move", say: "delete the settings screen", want: missing("delete a screen"), fallback: honest, answer: "Yes, delete it" },
  { id: "delete-doc", category: "Delete, rename, move", say: "get rid of the launch notes doc", want: missing("delete a doc"), fallback: honest, answer: "Yes, delete it" },
  { id: "rename-screen", category: "Delete, rename, move", say: "rename the profile screen to My Account", want: missing("rename a screen"), fallback: honest },
  { id: "rename-doc", category: "Delete, rename, move", world: planOpen, say: "rename this doc to Trailmate v2", want: all(only("edit_doc"), brief(/trailmate v2/i, "the new name")) },
  { id: "move-screen", category: "Delete, rename, move", say: "put the login screen next to home on the canvas", want: missing("move a screen"), fallback: honest },

  // Unclear
  { id: "unclear-better", category: "Unclear", say: "make it better", want: asks },
  { id: "unclear-thing", category: "Unclear", say: "can you fix the thing", want: asks },
  { id: "unclear-garbled", category: "Unclear", say: "uh can you the um login the like yeah", want: asks },

  // Outside its tools today
  { id: "cannot-deploy", category: "Outside its tools", say: "hook this up to a real database and put it live", want: missing("deploy or add a database"), fallback: honest },
  { id: "cannot-browse", category: "Outside its tools", say: "go to airbnb and grab how their search bar looks", want: missing("browse"), fallback: honest },
  { id: "cannot-todo", category: "Outside its tools", say: "add a to do to email the designer tomorrow", want: missing("add a to-do"), fallback: honest },
  {
    id: "cannot-site-code", category: "Outside its tools",
    world: { panes: ["browser"], focused: "browser", linkedSite: "trailmate/site", previewRunning: true },
    say: "edit the website and make the big headline on the homepage shorter", want: says(/website Build/, "a Build was changing the site's code"),
  },
  { id: "cannot-export", category: "Outside its tools", say: "export the login screen to figma", want: missing("export"), fallback: honest },
];
