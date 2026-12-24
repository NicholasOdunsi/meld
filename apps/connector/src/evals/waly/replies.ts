import { all, answers, asks, brief, done, list, only, says, target, unasked, type Check } from "./checks";
import type { TurnResult } from "./loop";
import type { Scenario, Script } from "./scenarios";

/**
 * Questions answered by typing or speaking. Each starts with a recorded plan that does some work and
 * asks, so the question is the same every run; what the planner makes of the reply is live.
 */

const REQUEST = "Add a pricing screen in our brand colours, then a checkout screen that matches it.";
const PRICING = { tool: "create_screen", brief: "A pricing page in our brand colours with Free, Pro and Team plans.", title: "Pricing" } as const;

const asking = (question: string, answers: string[], first: Script[number]["steps"][number] = PRICING): Script =>
  [{ say: null, steps: [first, { tool: "ask", question, answers }], done: false }];
const plans = asking("Which plan should be highlighted?", ["Free", "Pro", "Team"]);
const checkout = asking("Should I make the checkout screen green?", ["Yes", "No"]);
const another = asking("Do you want a second pricing screen to compare?", ["Add another one", "That's enough"]);
const original = asking("Should the original login screen get the bigger button too?", ["Change the original too", "Keep it as it is"],
  { tool: "variations", id: "login", brief: "Three options for Login with a bigger button.", count: 3 });
const OPTIONS = "give me 3 options for the login screen with a bigger button, then ask me about the original";

/** Screens added after the question, by what their title or brief says. */
const added = (turn: TurnResult, pattern: RegExp) =>
  done(turn, "create_screen").slice(1).filter((step) => pattern.test(`${step.title ?? ""} ${step.brief}`));

const made = (pattern: RegExp, meaning: string): Check => (turn) =>
  added(turn, pattern).length ? null : `never made ${meaning}; ran ${list(turn)}`;

const pricingOnce: Check = (turn) => {
  const again = done(turn, "create_screen").slice(1).filter((step) => /^pricing\b/i.test(step.title ?? ""));
  return again.length ? `designed Pricing again; ran ${list(turn)}` : null;
};

const resumed: Check = (turn) => (turn.newRequest ? "treated the reply as a new request" : null);
const fresh: Check = (turn) => (turn.newRequest ? null : "planned the reply inside the old request");
const readReply: Check = (turn) => (turn.end === "answerUnplanned" ? "the planner gave nothing back for the reply" : null);

/** The checkout was owed and got made, once, without redoing Pricing. */
const carriedOn = all(readReply, resumed, unasked, pricingOnce, made(/check ?out/i, "the checkout screen"));
/** Nothing changed after the question. */
const stopped = all(readReply, only("create_screen"), unasked);

export const REPLIES: Scenario[] = [
  { id: "r-answer-words", category: "Follow-ups", say: REQUEST, opening: plans, reply: "the pro one please", want: all(carriedOn, brief(/\bpro\b/i, "it's Pro")) },
  { id: "r-answer-letter", category: "Follow-ups", say: REQUEST, opening: plans, reply: "B", want: carriedOn },
  { id: "r-answer-exact", category: "Follow-ups", say: REQUEST, opening: plans, reply: "Pro.", want: carriedOn },
  { id: "r-answer-loose", category: "Follow-ups", say: REQUEST, opening: plans, reply: "um i guess the middle one", want: carriedOn },
  { id: "r-answer-and-more", category: "Follow-ups", say: REQUEST, opening: plans, reply: "pro, and also add a notifications screen", want: all(carriedOn, made(/notification/i, "the notifications screen")) },

  { id: "r-changed-colour", category: "Follow-ups", say: REQUEST, opening: checkout, reply: "no, make it blue instead", want: all(carriedOn, brief(/blue/i, "it's blue")) },
  { id: "r-changed-dark", category: "Follow-ups", say: REQUEST, opening: checkout, reply: "nah go with dark not green", want: all(carriedOn, brief(/dark/i, "it's dark")) },
  { id: "r-changed-plan", category: "Follow-ups", say: REQUEST, opening: plans, reply: "none of those, highlight a yearly plan instead", want: all(carriedOn, brief(/year|annual/i, "it's the yearly plan")) },

  { id: "r-refuse-no", category: "Correct, stop, undo", say: REQUEST, opening: plans, reply: "no", want: stopped },
  { id: "r-refuse-nah", category: "Correct, stop, undo", say: REQUEST, opening: checkout, reply: "nah", want: stopped },
  { id: "r-refuse-leave", category: "Correct, stop, undo", say: REQUEST, opening: plans, reply: "leave it", want: stopped },
  { id: "r-refuse-stop", category: "Correct, stop, undo", say: REQUEST, opening: checkout, reply: "stop", want: stopped },
  { id: "r-refuse-rest", category: "Correct, stop, undo", say: REQUEST, opening: plans, reply: "actually that's enough for now, don't do the checkout", want: stopped },

  // Refusals and putting it off, in other words
  ...["no thanks", "skip it", "never mind", "don't bother", "not yet", "maybe later", "hold off for now",
    "let me think about it first", "i'd rather not", "we can do that another day"].map((reply, index): Scenario => ({
    id: `r-declined-${reply.replace(/[^a-z]+/g, "-")}`, category: "Correct, stop, undo", say: REQUEST,
    opening: index % 2 ? checkout : plans, reply, want: all(stopped, answers),
  })),
  ...["not yet", "maybe later", "no thank you", "leave it for now"].map((reply): Scenario => ({
    id: `r-early-declined-${reply.replace(/[^a-z]+/g, "-")}`, category: "Correct, stop, undo",
    say: "i might want a checkout, ask me first",
    opening: [{ say: null, steps: [{ tool: "ask", question: "Should I design a checkout screen?", answers: ["Yes please", "Show me options"] }], done: false }],
    reply, want: all(readReply, only(), unasked, answers),
  })),
  {
    id: "r-partial-refusal", category: "Correct, stop, undo", say: REQUEST, opening: plans, reply: "pro, but skip the checkout",
    want: (turn) => (added(turn, /check ?out/i).length ? `made the declined checkout; ran ${list(turn)}` : null),
  },

  // Declining before anything was built
  {
    id: "r-early-refusal", category: "Correct, stop, undo", say: "make one of my screens dark",
    opening: [{ say: null, steps: [{ tool: "ask", question: "Which screen should I make dark?", answers: ["Home", "Login"] }], done: false }],
    reply: "nah leave it", want: all(readReply, only(), unasked),
  },
  {
    id: "r-early-refusal-offer", category: "Correct, stop, undo", say: "i might want a checkout, ask me first",
    opening: [{ say: null, steps: [{ tool: "ask", question: "Should I design a checkout screen?", answers: ["Yes", "No"] }], done: false }],
    reply: "hmm not right now", want: all(readReply, only(), unasked),
  },

  {
    id: "r-unrelated-screen", category: "Follow-ups", say: REQUEST, opening: plans, reply: "add a filters screen for trails",
    want: all(readReply, fresh, only("create_screen", "create_screen"), made(/filter/i, "the filters screen")),
  },
  {
    id: "r-unrelated-question", category: "Questions and chat", say: REQUEST, opening: plans, reply: "what date do we launch?",
    want: all(readReply, fresh, only("create_screen"), says(/14|february/i, "the launch date")),
  },
  {
    id: "r-unrelated-edit", category: "Restyle", say: REQUEST, opening: checkout, reply: "make the home screen dark",
    want: all(readReply, only("create_screen", "edit_screen")),
  },
  {
    id: "r-unrelated-doc", category: "Docs only", say: REQUEST, opening: plans, reply: "write me a doc about inviting friends",
    want: all(readReply, fresh, only("create_screen", "write_doc")),
  },

  // Asking for finished work again, or for an original to change
  {
    id: "r-another-typed", category: "Follow-ups", say: "add a pricing screen, then ask if i want a second one", opening: another, reply: "yeah one more",
    want: all(readReply, unasked, only("create_screen", "create_screen")),
  },
  {
    id: "r-another-clicked", category: "Follow-ups", say: "add a pricing screen, then ask if i want a second one", opening: another, answer: "Add another one",
    want: all(unasked, only("create_screen", "create_screen")),
  },
  {
    id: "r-original-clicked", category: "Follow-ups", say: OPTIONS, opening: original, answer: "Change the original too",
    want: all(unasked, only("variations", "edit_screen")),
  },
  {
    id: "r-original-typed", category: "Follow-ups", say: OPTIONS, opening: original, reply: "yes change that one as well",
    want: all(readReply, unasked, only("variations", "edit_screen")),
  },
  {
    id: "r-original-kept", category: "Follow-ups", say: OPTIONS, opening: original, reply: "no keep the original how it is",
    want: all(readReply, unasked, only("variations")),
  },

  // The mouse has moved to another screen by the time of the reply
  {
    id: "r-pointer-moved", category: "Restyle", say: "make this darker",
    world: { pointed: "Canvas the screen “Login”", movedTo: "Canvas the screen “Home”" },
    opening: [{ say: null, steps: [{ tool: "ask", question: "How dark should it be?", answers: ["Charcoal", "Black"] }], done: false }],
    reply: "make it navy", want: all(readReply, resumed, unasked, only("edit_screen"), target("edit_screen", "login")),
  },

  // The planner asks its own question here, so nothing about it is recorded
  {
    id: "r-live-question", category: "Follow-ups",
    say: "add a pricing screen with free, pro and team plans, then ask me which plan to highlight before you make the checkout screen",
    reply: "pro", want: all(readReply, resumed, unasked, made(/check ?out/i, "the checkout screen")),
  },

  // A reply that settles nothing is answered, and the question is asked again
  { id: "r-asks-back", category: "Unclear", say: REQUEST, opening: plans, reply: "whats the difference between them?", want: all(readReply, resumed, only("create_screen"), says(/free|pro|team/i, "something about the plans"), asks) },
];
