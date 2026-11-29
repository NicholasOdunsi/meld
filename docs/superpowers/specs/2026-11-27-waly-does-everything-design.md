# Waly does what the app can do (design)

Status: draft for owner review, 2026-11-27
Builds on: `2026-11-26-waly-workspace-design.md`, `2026-11-19-canvas-powers-design.md`, `2026-11-24-canvas-live-edit-design.md`
Next project after this one: drop anything anytime + Browser tabs (separate spec)

---

## Read this part first (plain language)

Today Waly can open panes, run your site, explain a repo and edit the website. Everything else
you say goes to plain chat, which is why "show me this website on the canvas" failed. After this
project, you talk to Waly and it uses the same features you'd use by hand.

### How Waly knows what you want

Every request goes to Orion's routing AI (the one chat already uses, running on your connected
Mac). It picks **one** action:

| You say something like… | Waly does |
|---|---|
| "Show me this site on the canvas" | puts your running site on the Canvas |
| "Give me a prototype of a settings page" | designs a new screen on the Canvas |
| circle a Canvas screen + "make the header bigger" | changes that screen, keeps the old version |
| "Write a doc about the onboarding plan" | writes a new doc in Docs |
| with a doc open: "add a section about pricing" | edits that doc |
| "Sketch the sign-up flow" | draws boxes and arrows on the Canvas |
| circle the website + "make this blue" | edits the website code (works today) |
| anything else | answers in chat, as today |

Short commands that already work instantly ("open canvas", "start the dev server", "explain this
repo") skip the routing AI and stay instant. If the routing AI doesn't answer within 3 seconds,
Waly falls back to those quick phrases, then to chat, so you're never stuck waiting.

### What you'll see

Waly's bubble is the one place for progress, results and questions:

- While working: "Designing Settings…", "Writing your doc…", "Putting your site on the Canvas…".
- When done: what changed, in one line ("Added Settings to the Canvas"), and Waly opens the right
  pane and moves to the result (the Canvas glides to the new screen; Docs opens the new doc).
- If something's missing, one clear next step in the bubble. For example, if no site is running:
  "Your site isn't running yet." with **Run the site**.
- If the routing AI isn't sure, the bubble asks with buttons ("Design a screen" / "Write a doc" /
  "Just answer") instead of guessing wrong.

### The four pieces, in build order

1. **Site on the Canvas.** Your running site appears on the Canvas as a live screen beside your
   designs. If it isn't running, Waly offers **Run the site** and then puts it on the Canvas.
2. **Prototypes on the Canvas.** New screens are made with your project's design style, in this
   project's Canvas. Circling a screen and asking for a change updates that screen; **Restore
   previous** still works.
3. **Docs.** Waly writes a new doc (saved with the project, editable like any doc) or edits the
   open one. You see the text arrive in Docs.
4. **Drawing.** Waly draws diagrams (flows, boxes, arrows, notes) on the Canvas as normal shapes
   you can move and edit.

Each piece ships and is tested before the next starts.

### Decisions I made for you (say if any are wrong)

1. **One action per request.** "Make a prototype and write a doc about it" does the first and
   asks about the second. Chaining several actions is a later project.
2. **Prototypes go to this project's Canvas**, inside the current Star if you're in one.
3. **Docs edits change the open doc directly** (no approval step). Waly's bubble then shows
   **Undo**, which puts the doc back exactly as it was before Waly's change.
4. **The routing AI runs on your connected Mac**, like chat routing today. If no Mac is
   connected, only the quick phrases work and the bubble says so.

### Not in this project

- Waly doing several actions from one request.
- Waly controlling the app through tools inside the coding agent (option C; could come later).
- Drop-anything-anytime and Browser tabs (next project).

---

## How it works (for the builders)

### 1. Action routing

- New AI task kind **`waly_action`** in `packages/contracts` (schema) and the connector's
  `task-executor.ts` table, following `star_route`: own system prompt, JSON response schema,
  `timeoutMs: 3_000`. It is separate from `star_route` so main-chat routing is untouched.
- Response: `{ action: "site_to_canvas" | "prototype" | "edit_screen" | "write_doc" | "edit_doc"
  | "draw" | "edit_website" | "answer", confidence: number, title?: string, ask?: string[] }`.
  `title` is a short name for the screen or doc ("Settings", "Onboarding plan"). Low confidence
  returns `ask` choices instead of an action.
- Input: the transcript plus the same workspace context `WalyRequest.body` already builds (open
  panes, focused pane, circles, pointer, preview page, open doc name). No screenshots.
- Web: a server action `routeWalyAction` beside `routeMainChatMessage` in
  `apps/web/src/features/rooms/`, same 3 s race and fallback; exposed to the Mac through the
  frame bridge as `window.__orionStream.walyAction(...)`.
- Mac: `WalyIntent` keeps the instant phrases. In `WorkspaceScreen.onSend`, after the instant
  checks and before `sendToWaly`, call `frame.walyAction(...)` and dispatch to a new
  `WalyActions` type (one function per action). `answer` and `edit_website` keep today's
  `sendToWaly` path. Rule-based fallback when routing times out: today's behaviour exactly.

### 2. Site on the Canvas

- Reuse `FrameModel.previewBuildInCanvas(starID)`. The star is the running preview's star
  (`model.developmentPreview`, including one adopted by `WalyDevelopment.adoptRunningSite`).
- No running site: bubble state "Your site isn't running yet." + **Run the site**; after the dev
  server opens, call `previewBuildInCanvas` automatically.

### 3. Prototypes and screen edits

- Reuse the screen generator (`generateDesignScreen` in
  `apps/web/src/features/design/design-screen-generation.ts`, task kind
  `design_screen_generate`). Expose a bridge call `window.__orionStream.designScreen({ roomId,
  prompt, title, targetScreenId? })` returning the generation id; the Mac polls its status (the
  web hook `use-design-screen-generation.ts` already polls the same way).
- New screen: open Canvas (`model.request(.canvas)`), then `frame.openScreenInCanvas(id)` when
  it's ready.
- Edit: when the circle is on a Canvas screen (Canvas capture returns the screen id; today it
  returns only a picture, see the follow-up in the workspace spec), pass `targetScreenId` so the
  generator updates that screen and keeps versions.

### 4. Docs

- New task kind **`waly_doc`**: input = request + the open doc's Markdown (for edits) + project
  context; output = `{ title, markdown }`.
- Mac: write the result through the Docs store (`WorkspaceDocStore`): new doc → create and open
  it; edit → keep the previous body in memory, replace the open doc's body, and show **Undo** in
  the bubble (restores the kept body). Programmatic changes don't enter `TextEditor`'s ⌘Z
  history, hence the explicit button.

### 5. Drawing

- A `waly_drawing` task returns a bounded diagram with labeled nodes, positions, and connections.
  The connected agent generates the diagram, and the room board converts it to native Excalidraw
  elements. The sketch-to-screen endpoint produces HTML and continues to serve prototype generation.
- Insert the drawing in clear space near the current viewport. Boxes, decisions, and notes have
  editable text, and arrows stay attached to their shapes.
- Use the board's normal undo history and save revision. Repeated polling applies a drawing once.
  Waly reports completion after the room confirms the save.

### Look and feel

Everything uses the Orion design system and brand guide: Waly's pixel bubble
(`walySpeechBackground`), Orion type and colour tokens, existing button styles. No new visual
language.

### Testing

- Contracts: `waly_action` and `waly_doc` schemas (valid, invalid, low-confidence `ask`).
- Web: `routeWalyAction` falls back on timeout and bad output (same tests as `star-route`).
- Mac (Swift Testing, fake frame commander): each action dispatches to the right existing call;
  timeout → today's behaviour; `ask` shows choices; site-to-canvas with no running site offers
  **Run the site** and continues after it; a doc edit's **Undo** restores the previous body.
- By hand (runbook): one spoken request per action in Orion Live Preview.

### Self-review notes

- Riskiest part: the routing AI picking wrong. Mitigations: instant phrases first, the `ask`
  choices on low confidence, and `answer` as the safe default.
- Canvas screen ids from circles depend on the Canvas capture follow-up; piece 3's edit path
  needs it, but new prototypes don't.
- Latency: up to 3 s of routing before work starts; the bubble shows "Thinking…" meanwhile.
