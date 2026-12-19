import type { WalyStepResult } from "./waly-step";

/** Recorded plans for the owner's requests. The live eval sends `request` and `snapshot` to the model. */
export interface WalyStepFixture {
  id: string;
  request: string;
  snapshot: string;
  tools: readonly string[];
  output: WalyStepResult;
}

const picnic = `Project: Pocket Picnic
The product is the project, never Orion.
Open panes: Canvas (focused).
Docs:
- doc-picnic Pocket Picnic plan
  Onboarding is splash, then Choose Your Vibe, then Home. Choose Your Vibe already exists. End on Home.
Screens:
- choose-your-vibe Choose Your Vibe (mobile) in Onboarding
- home Home (mobile) in Onboarding
Flows:
- Onboarding: Choose Your Vibe, Home
Linked site: none
Preview running: no`;

export const WALY_STEP_FIXTURES: readonly WalyStepFixture[] = [
  {
    id: "colours-and-fonts",
    request: "show our colours and fonts on the canvas",
    snapshot: `Project: Pocket Picnic
The product is the project, never Orion.
Open panes: Canvas (focused).
Screens:
- home Home (mobile)
Linked site: none
Preview running: no`,
    tools: ["make_board"],
    output: {
      say: "I'll put your colours and fonts on the canvas.",
      requestType: "create_screen",
      steps: [{
        tool: "make_board",
        brief: "Show the project's colours and fonts as one visual board.",
        title: "Colours and fonts",
      }],
      done: true,
    },
  },
  {
    id: "onboarding-flow",
    request: "do a proper onboarding flow",
    snapshot: picnic,
    tools: ["design_flow"],
    output: {
      say: "I'll plan onboarding from the Pocket Picnic doc, reuse Choose Your Vibe, and end on Home.",
      requestType: "create_flow",
      steps: [{
        tool: "design_flow",
        brief: "A proper onboarding flow from the Pocket Picnic plan.",
        title: "Onboarding",
        docIds: ["doc-picnic"],
        reuseKeys: ["choose-your-vibe"],
        endOn: "home",
      }],
      done: true,
    },
  },
  {
    id: "write-then-design",
    request: "write a doc for my picnic app. plan the whole flow first before we build",
    snapshot: `Project: Pocket Picnic
The product is the project, never Orion.
Open panes: Docs (focused).
Docs:
- doc-blank Untitled (open)
Linked site: none
Preview running: no`,
    tools: ["write_doc", "design_flow"],
    output: {
      say: "I'll write the plan, then design the flow.",
      requestType: "create_flow",
      steps: [
        {
          tool: "write_doc",
          brief: "A plan for the picnic app covering the whole flow before any screens are built.",
          title: "Picnic plan",
        },
        {
          tool: "design_flow",
          brief: "Plan the whole picnic app flow from the doc just written.",
          title: "Picnic",
          docIds: [],
          reuseKeys: [],
          endOn: null,
        },
      ],
      done: true,
    },
  },
  {
    id: "colours-doc-then-board",
    request: "write a short doc about our colours, then show the design system on the canvas",
    snapshot: `Project: Pocket Picnic
The product is the project, never Orion.
Open panes: Canvas (focused).
Screens:
- home Home (mobile)
Linked site: none
Preview running: no`,
    tools: ["write_doc", "make_board"],
    output: {
      say: "I'll write a short doc about the colours, then put the design system on the canvas.",
      requestType: "create_screen",
      steps: [
        {
          tool: "write_doc",
          brief: "A short doc about Pocket Picnic's colours.",
          title: "Colours",
        },
        {
          tool: "make_board",
          brief: "Show the design system, including the colours from the doc, as one visual board.",
          title: "Design system",
        },
      ],
      done: true,
    },
  },
  {
    id: "show-site",
    request: "show the site on canvas",
    snapshot: `Project: Pocket Picnic
The product is the project, never Orion.
Open panes: Canvas (focused).
Linked site: pocket/picnic
Preview running: yes`,
    tools: ["show_site"],
    output: {
      say: "I'll open the site on the canvas.",
      requestType: "answer",
      steps: [{ tool: "show_site" }],
      done: true,
    },
  },
  {
    id: "make-this-red",
    request: "make this red",
    snapshot: `Project: Pocket Picnic
The product is the project, never Orion.
Open panes: Browser (focused).
Circled: Browser button.
Preview running: yes
Linked site: pocket/picnic`,
    tools: ["edit_element"],
    output: {
      say: "I'll make that red.",
      requestType: "edit_scoped",
      steps: [{
        tool: "edit_element",
        edit: { kind: "color", value: "#ef4444", snippet: null, position: null },
      }],
      done: true,
    },
  },
];
