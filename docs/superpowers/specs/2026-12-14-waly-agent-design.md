# Waly thinks for itself: from a menu to an agent

Date: 2026-12-14 · Status: draft for the owner's approval

## In plain words

Today Waly works like a **menu**. It hears you, picks *one* option from a short list (write a doc, make screens, edit a screen, draw, show the site…), and runs the code we wrote for that option. When nothing on the list fits, it squeezes your request into the closest option and gets it wrong. Example: "show our colours and fonts" became app screens.

After this change Waly works like an **assistant with hands**:

1. **It looks around first.** It knows:
   - the project's name;
   - every doc in the project and what it says;
   - every screen, flow and board on the Canvas;
   - what's open, and what you're pointing at or have circled.
2. **It makes a short plan**, for example: "read the Pocket Picnic plan → plan the onboarding flow from it, ending on the existing Home screen → open Canvas and show it".
3. **It does the steps itself**: it opens the right pane, reads, writes, builds and edits. It tells you in its bubble what it's doing.
4. **It checks and carries on.** If a step gives it new information, or fails, it re-thinks the remaining steps. It stops when the job is done or when it needs you.
5. **It asks only when it matters**, such as deleting something or a request that's truly unclear. It doesn't ask for things it can work out.

What you'll notice:
- Waly opens the right things on its own.
- It uses your existing doc and screens instead of starting from scratch.
- It can do several things from one sentence ("write the plan and then design the onboarding").
- New kinds of request work without us building a new feature for each one.

## What stays the same

- **Same safety boundary.** The AI still never runs commands or touches your files directly. Each decision is a plain "here's what I want to do next" answer, and Orion carries it out with the code we already trust. The connector keeps running the AI with no tools.
- **Same building blocks.** Today's actions become Waly's *tools*: doc writer, flow planner/builder, screen editor, board maker, drawing, element edit, show site.
- **Same voice and look.** The keyboard, ⌥ to talk, the bubble and the pill all stay as they are.

## How it works (technical)

### The loop

```
owner speaks
  → Mac builds a Project Snapshot (below)
  → step 1: ai_task `waly_step` (connector, tool-less structured output)
       in: request, snapshot, history of steps taken (empty)
       out: { say, steps: [ {tool, args}, … ], done }
  → Mac runs the steps in order through the existing handlers
       (each step's result is appended to the history)
  → if a step was a "look" tool, failed, or the model set done=false:
       call `waly_step` again with the updated history (max 6 rounds)
  → done: final pill / bubble
```

- **One round is usually enough.** The model returns a short list of steps, not one step at a time. That keeps a normal request to a single AI call, about the same speed as today's chooser. Re-planning happens only after a "look" step, a failure, or an explicit `done: false`.
- Long jobs, such as building a flow, keep their existing progress UI ("Planning…", "Designing 5 screens… (2 of 5)"). The loop waits on them the same way the current handlers do. Esc cancels the whole loop, as it does today.
- Hard limits:
  - at most 6 rounds and 12 steps per request;
  - one long build at a time;
  - the loop stops if the owner summons Waly again or switches project. The existing `cancels` and session checks are reused.

### Project Snapshot (what Waly sees)

The Mac builds the snapshot, capped at about 16k characters:
- the project's name, and that the product is the project, never "Orion";
- open panes, the focused pane, and circled or pointed items (as today);
- docs: id, title, updated time, and the first ~600 characters of each (up to 8 docs). The open doc is included in full, up to the existing 12k cap;
- Canvas: screens (key, name, form factor, which flow), flows (name, screens in order), and boards (marked as boards);
- the linked site/repo, if any, and whether a live preview is running;
- the last 3 Waly requests and what it did, so "no, I meant…" works.

### Tools

| Tool | What it does | Built on |
|---|---|---|
| `open` / `close` | open or close Docs, Canvas or Browser; focus an item (doc, screen, flow card) | WorkspaceModel panes and focus |
| `read_doc` *(look)* | full text of one doc, returned to the next round | docs store |
| `write_doc` / `edit_doc` | new doc from a brief / revise a doc | WalyDocuments |
| `design_flow` | plan and build a flow from a brief. Args: doc ids to follow, existing screen keys to reuse or end on | WalyDesign.designFlow + planner |
| `edit_screen` | change one screen | WalyDesign.generate(screen:) |
| `make_board` | one visual board (design system, mood board, journey…) | WalyDesign.board (PR #71) |
| `draw` | sketch / diagram | drawing task |
| `edit_element` | change a circled element in a running app | WalyElementEditor |
| `show_site` | open the live site on Canvas | WalyDevelopment.showSiteOnCanvas |
| `ask` | ask the owner a question with up to 3 suggested answers, then continue | walyQuestion |
| `say` | answer or explain, without changing anything | bubble |

- Every tool's arguments are validated against a shared contract in `packages/contracts`, the same way `WalyActionResultSchema` is today. A bad step is reported back to the model as a failed step, not a crash.
- Destructive steps (delete or replace) are not in the toolset in phase 1.

### The prompt (`waly-step-prompt.ts`)

- It is short and mostly describes tools. There are no long lists of example phrasings: the model is trusted to understand.
- Rules:
  - Follow the project's plan doc.
  - Reuse existing screens.
  - Boards are not app screens.
  - Prefer acting over asking.
  - Ask only for deletions or true ambiguity.
  - Keep `say` to one short sentence in the owner's language.

### Rollout

1. **Phase 1, the loop with today's actions as tools.**
   - Ship it behind the `orion.walyAgent` flag. It is on for the owner and the old chooser stays as a fallback.
   - Old Mac apps keep using `waly_action`, so the web must keep supporting it until the next Mac release.
2. **Phase 2, looking and asking.** Add the `read_doc` re-planning, `ask` with suggested answers, and memory of recent requests.
3. **Phase 3, checking its own work.** After building, Waly reads back what it made (screen names, flow links) and fixes obvious misses, such as a dead link or a screen that doesn't follow the doc. It then says what it did.

After phase 1 has run cleanly for a few days, remove the old `waly_action` chooser.

### How we'll know it works (evals)

There is a fixture set of the owner's real requests from the logs, each with its snapshot and the expected tool plan:
- "show our colours and fonts on the canvas" → `make_board`;
- "do a proper onboarding flow" with the Pocket Picnic doc closed → `design_flow` following the doc, reusing Choose Your Vibe and ending on Home;
- "write a doc for my picnic app… plan the whole flow first before we build" → `write_doc`, then `design_flow`;
- "show the site on canvas" → `show_site`;
- "make this red" while a button is circled → `edit_element`.

Contract tests check that the prompt and parser accept these plans. A manual `pnpm eval:waly` script runs the fixtures against the real model before each release. We hand-test in Orion Preview against a local copy.

### Out of scope

- Waly writing app code in Build mode. That already has its own agent (T3 engine).
- Deleting things.
- Multi-project requests.

## Open question for the owner

1. **Ask less or ask more?** The default: Waly just does it, and asks only before deleting or when it really can't tell. The alternative: it shows its plan for anything bigger than one step and waits for "go".
