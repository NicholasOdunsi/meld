# Canvas prototype flows: design

Date: 2026-12-12 · Mac app only (the web Canvas stays as it is) · Mockups: `.context/.superpowers/brainstorm/92738-1797111302/content/` in the las-vegas workspace (`flow-layout.html`, `flow-cards.html`, `github-flow.html`)

---

## Read this part first (plain language)

**What you get**

1. **A flow is one card on the Canvas.** When Waly designs "an onboarding flow", you don't get seven loose screens any more. You get one card called **Onboarding** showing its first screen, with a ▶ button and a **See full flow** button above it.
2. **▶ means "use it".** Press it and that same card comes alive. Tap a button and the card changes to the screen that button leads to, right where it is. Nothing slides around the Canvas. A small ‹ in the card's top bar goes back. Press ■ or Esc to stop.
3. **See full flow spreads it out like a site map.** The card opens into the main path, left to right, with a blue arrow between screens. Each arrow is labelled with the button that leads there ("Get started", "Continue"). Side screens (errors, "Forgot password", "Skip for now") are tucked under the screen they come from behind a small **+2 more** chip. Click the chip to show them, joined by grey dashed lines. **Fold** turns it back into one card. Things to the right of the card move over to make room, and move back when you fold.
4. **Click any screen in the full flow** and it folds back into the card, opened on that screen and ready to use.
5. **Waly plans before it designs.** For "design an onboarding flow from my doc", Waly first writes a plan: the flow's name, its screens in order, the side screens, and which button goes where. It reads your open document to do that. It then builds the screens from that plan, so the links match. Waly's bubble says "Planning Onboarding…", then "Designing 7 screens…".
6. **The same works for apps imported from GitHub.** The first time a GitHub app opens on the Canvas, Orion reads its code in the background and finds its pages and links. It then splits them into flows (for example "Shopping" and "Account"). Each flow becomes a card like the ones above. ▶ lets you use the real running site in the card, with a small address bar showing the page. See full flow shows a small picture of each page with arrows named after the links. Until the reading is done, See full flow says "Reading your code…".
7. **Old projects keep working.** Screens you already have stay where they are. Their buttons now work when you press ▶: tapping a button that leads to another screen changes the frame to that screen, the same as in a flow card.

**What you'll notice first:** design a flow with Waly, press ▶ on the new card, and tap through it like an app.

**Decisions I made for you** (none change what you'll see; tell me if any feel wrong):

- Where a flow card sits, whether it's spread out, and which "+more" chips are open are saved with the Canvas. They're there when you come back.
- Arrow labels hide when you zoom far out, so the map doesn't turn into clutter. Below 40% zoom you see only the arrows.
- In a GitHub flow card, only the card you're using runs the live site. The others show a picture of their page. This keeps the Mac fast. A small **Refresh map** item updates the flows after the code changes.
- A flow has at most 12 screens, because that's what Waly can build in one go today. Bigger requests get split into several flows.
- This builds on the open-doc change in PR #68 (https://github.com/NicholasOdunsi/meld/pull/68). This work starts from that branch, so #68 should be merged first.

---

## Technical design (for implementers)

### What exists today (verified 2026-12-12)

- Generated design screens are "legacy" versions: markup + styles + `actions[{id,label,targetScreenKey}]`, with `data-meld-action` in the markup. `design_screens.screen_key` is unique among a room's live screens (Policy A, migration `202608150011`).
- Hand-made and React screens (`source_kind` html/react) link with `data-goto="key"` / `orion.goto("key")`. `extractLinks` saves the keys in `design_screen_versions.links`. The frame posts `{source:"orion-frame",type:"goto",screenKey}`.
- **The Mac ignores `goto`.** In `LiveScreenSession.receive`, `case .goto: break`, and the web live controller does the same. For legacy screens, the single-screen preview (`buildFramePreviewDoc`) can't follow an action, because the target isn't in the document. The harness only sets `data-meld-unresolved`. This is why Play feels disconnected.
- `StreamScreen` (OrionAppCore) has no `screenKey` and no links. The web stream snapshot (`native-stream-bridge.tsx`) doesn't send them.
- Every built screen becomes its own loose board frame (`BoardScreenFrames.missing`, link `orion-screen://ds-<id>`).
- `WalyDesign.generate` sends one instruction (≤4,000 chars) to `generateDesignScreen`. That queues one `design_screen_generate` task, which can return a batch of up to `SCREEN_BATCH_MAX` = 12 screens. PR #68 adds `WalyDesign.brief`, which appends the open doc within the 4,000 cap.
- `user-flow-generate-prompt.ts` is the old web PRD flowchart (decision/end nodes for tldraw). It doesn't plan screens and isn't used by the Mac. **Not reused.** Its node/edge shape is too abstract for building screens.
- GitHub imports: `WalyDevelopment` runs a Build Star in the linked repo (`purpose: .explain` reads code and replies), then `frame.showBuildInCanvas` shows the live dev server in a Star area (`StarPreviewLayer`). `FrameModel` can navigate the preview (`window.__orionFrame.navigate(path)`).

### Part 1: links work and flow cards (Mac + small web change)

**1a. Stream carries keys and links.** `native-stream-bridge.tsx` adds two fields to each screen row:

- `screenKey: string | null`
- `links: {label: string, targetKey: string}[]`. For legacy screens these come from the current version's actions (screen and layout actions, labels ≤80 chars). For html/react screens they come from `design_screen_versions.links`, with the label set to the target screen's name.

`StreamSnapshot` parses them into new `StreamScreen.screenKey` and `StreamScreen.links: [StreamScreenLink]`. Both default to empty, so old payloads still decode. Cap: 40 links per screen. Anything malformed is dropped.

**1b. Legacy preview emits goto.** In the single-screen preview document, when a clicked action's target isn't in the document but the action has a `targetScreenKey`, the harness posts `{source:"orion-frame", type:"goto", screenKey}` to the parent. The key is carried on the route table alongside the resolved id. The existing `LiveFrameMessage` regex already accepts screen keys. Layout nav actions (`layout__*`) do the same.

**1c. Mac follows goto in place.** A new `ScreenPlayRoute` (OrionAppCore, pure) holds the current screen id and a back stack (max 50). It resolves a key to a screen id using `StreamScreen.screenKey` among built screens. When a frame or card is playing and receives `.goto(key)`:

- if the key resolves, the host closes the current `LiveScreenSession`, opens one for the target design screen in the **same board element's box**, pushes the previous screen onto the back stack, and keeps `usingIt = true`;
- if it doesn't resolve, Waly shows the pill "That button doesn't lead anywhere yet".

The sleeping picture of the element stays on the element's own screen. Only the live layer swaps. When the target's form factor differs, the live view letterboxes inside the box rather than resizing the element. The ‹ back control appears on the element's header row (`ScreenPlayLayer`) while the back stack isn't empty. Stop clears the route and returns to the element's own screen.

**1d. Flows as data (Mac, pure).** `PrototypeFlow` (OrionAppCore):

```swift
struct PrototypeFlow: Equatable, Sendable {
    let id: String              // design_flows.id
    let name: String
    let kind: Kind              // .design, .site
    let main: [Node]            // ordered main path
    let side: [SideNode]        // each with `from` (a main or side node id)
    let edges: [Edge]           // from, to, label, isSide
}
```

`FlowEdges.derive(flow:screens:)` builds design-flow edges from the screens' real `links`. The saved plan's links are used only for screens that aren't built yet, so lines can't drift from the buttons. A link to a screen outside the flow isn't drawn in the map, but still works when you press ▶. Flows come only from Part 2 (stored plans) and Part 3 (site maps). Orion doesn't guess flows for old loose screens.

**1e. Full-flow layout (pure, tested).** `FlowMapLayout.layout(flow:openSides:frameSize:)` returns node rects, edge paths and chip rects in the card's local space, at one scale:

- main nodes in one row, gap = 0.55 × node width;
- side nodes at 0.8 × scale in a row below their `from` node, shown only when `openSides` contains `from`; otherwise one "+N more" chip under the node;
- main edges are straight arrows at 62% of node height; side edges are cubic curves from the bottom centre of `from` to the top centre of the side node;
- the label sits at the edge midpoint, 14 pt above it for main edges.

**1f. The flow card element.** A new board element: an `embeddable` with link `orion-flow://<flowID>`. Its `customData` holds `{ expanded: Bool, openSides: [String], shownScreenID: String?, foldedSize: [w,h] }`. `BoardDocument` validation accepts the new link prefix and keeps it round-trip safe (raw-backed). `FlowCardLayer` (new, beside `ScreenPlayLayer`) draws for each flow element:

- a header row: name, "N screens", ▶/■ (hidden while expanded), ‹ (while the back stack isn't empty), and **See full flow** / **Fold**;
- folded: the shown screen through the existing sleeping-picture / live-session path, keyed by the screen's `ds-<id>`;
- expanded: the `FlowMapLayout` result, with screen pictures from `BoardScreenPictures`, lines in `OrionColorRole.accent` (main, 2 pt) and `textSecondary` at 45% (side, dashed 5/5), plus pill labels. Labels hide below zoom 0.4. Clicking a node sets `shownScreenID`, folds, and starts play.

**Expand/fold shifting:** expanding grows the element to the map size and shifts every non-deleted element whose box starts at or right of the card's old right edge, and overlaps the card's new vertical span, right by the width gained. It's one `store.edit` (one undo step). Folding shifts the same elements back by the same amount and restores `foldedSize`.

**1g. Placement.** `BoardScreenFrames.missing` skips screens that belong to a stored flow. For each stored flow without a card, it adds one flow card (folded, sized to the start screen's form factor) right of everything. `focusWorkspaceScreen` for a screen in a flow fits that flow's card.

### Part 2: Waly plans the flow, then builds it

**2a. Storage.** Migration `design_flows`:

```
id uuid pk, room_id uuid fk rooms, name text (1–120), kind text check in ('design','site'),
star_id uuid null, plan jsonb not null, plan_task_id uuid null, build_task_id uuid null,
status text check in ('planning','building','ready','failed'), created_at, updated_at, deleted_at
```

RLS matches `design_screens` (room members read; editors write through security-definer RPCs only). RPCs:

- `create_design_flow_plan(room, instruction)` creates the row plus a `design_flow_plan` ai task;
- `start_design_flow_build(flow)` sets `build_task_id` only when it's null (idempotent claim);
- `save_site_flows(room, star, flows jsonb)` replaces that Star's site flows.

The new task kind is added to the enum **and the enum parity check** (the lesson from #64).

**2b. Plan task (connector).** `design-flow-plan-prompt.ts`, version `design-flow-plan-v1`. Input: the request, the open doc (≤12,000 chars, longer than the 4,000 screen cap, because planning is where the doc matters most), existing screen keys/names and existing flow names. Output, strict JSON schema:

```
{ flowName, screens:[{ key, name, role:"main"|"side", from:key|null, purpose ≤300 }],
  links:[{ from, to, label ≤80 }] }
```

Rules: 1–12 screens, at least one main screen; main screens have `from: null` and are listed in path order (the first is the start); every side screen's `from` exists, keys unique and not already used in the room, every link endpoint exists. **Add the matching branch to `validateTaskResult` in `provider-adapter.ts`.** Without it the result falls through to the PRD schema and comes back `malformed_output` (the #67 lesson).

**2c. Build (web).** New server actions in `design-flow-generation.ts`:

- `generateDesignFlow({roomId, instruction, docTitle?, docText?})` → `{flowId, taskId}`
- `getDesignFlowStatus(flowId)` → `planning | building{ready,total} | ready{flowId, screenIDs} | failed{message}`

When the status read sees a finished plan and `build_task_id` is null, it validates the plan (renaming any key that now collides by adding `-2`, `-3`) and calls `start_design_flow_build`. It then queues `design_screen_generate` with an instruction built by `combineInstructionWithBlocks`: the request, then a protected **FLOW PLAN** block (every screen's key, name, role and purpose, plus "these actions must exist with these targetScreenKeys and labels"), then the doc, which is the part that gets trimmed. Plans with more than 6 screens build in two batches: main path first, then side screens. The second batch sees the first batch's layouts and keys through the existing generation context. Screens join the flow by `screen_key` ∈ plan keys within the room.

**2d. Mac.** `WalyDesign.generate` with no circled screen calls the new bridge methods `designFlow` and `designFlowStatus` instead of `designScreen`. The brief is #68's `brief`, with a 12,000-character doc budget for the plan call. Progress text: "Planning <name>…" → "Designing N screens… (k of N ready)" → pill "Added <name> to Canvas", then focus the flow card. Updating one circled screen keeps the current single-screen path. `StreamSnapshot` gains `flows: [StreamFlow]` (id, name, kind, status, starID, plan) from the bridge.

### Part 3: GitHub flows

**3a. Reading the code.** A new `WalyDevelopment` purpose, `.mapFlows`. It runs a Build Star in the linked repo with a read-only prompt that asks for JSON only:

```
{ flows:[{ name, pages:[{ route, samplePath, name, role:"main"|"side", from:route|null }],
  links:[{ from, to, label ≤80 }] }] }
```

At most 4 flows, 12 pages each. `route` is the code route (`/products/[id]`) and `samplePath` a real path to open (`/products/gooseneck-kettle`, or the route itself when it has no parameters). `SiteFlowPlan.parse(reply:)` (OrionAppCore, pure) pulls the first JSON object out of the reply and validates it by the same rules as 2b. Approvals follow the existing explain path, which auto-approves read-only steps. It starts automatically the first time a Star's site opens on Canvas, and again from **Refresh map**. It's saved through `save_site_flows`.

**3b. Cards.** When site flows exist for a Star, its Star area is replaced, in the same place, by one flow card per flow (kind `.site`), laid out left to right. Folded: the card you last pressed ▶ on hosts the live preview (`StarPreviewLayer` path) at its `samplePath`. Other cards show a cached snapshot. Snapshots: an offscreen `WKWebView` loads `previewURL + samplePath` at 1280×800, waits for load + 800 ms, then takes the picture, cached per Star + path. A small address bar shows the live page's path. `SiteRouteMatcher` (pure) maps the live URL path to a route (`[param]` and `[...rest]` segments) to show "on <page>" and outline the node when you expand. Clicking a node folds and navigates the live preview to its `samplePath`. Before the map exists, See full flow shows "Reading your code…" with the page count once known.

### Errors and edge cases

- A plan that fails validation: Waly says "I couldn't plan that flow. Try again." and the row is marked failed. Nothing goes on the Canvas.
- The build batch fails after the plan: the flow card still appears, showing built screens. Unbuilt plan screens show as "Not built" placeholders in the full flow, and ▶ on a link to them shows the "doesn't lead anywhere yet" pill.
- A screen deleted from a flow: it drops out of the map, and links to it become dead (pill).
- Two flows can't share a screen key. The planner is told the existing keys, and the server renames on collision.
- The site preview isn't running: cards show snapshots, and ▶ starts the preview through the existing `startPreview` path.
- A site map reply that isn't valid: Waly bubble "I couldn't map this site's pages", and the Star area stays as it is.

### Testing

- Swift (`swift test --no-parallel`): `ScreenPlayRoute` (resolve, back, unknown key), `FlowEdges.derive`, `FlowMapLayout` (positions, chips, open sides, label hiding threshold), expand/fold shifting (shift set, undo, restore), `SiteFlowPlan.parse` (good, extra prose, bad refs, limits), `SiteRouteMatcher`, `StreamSnapshot` decoding of the new fields (present and absent), `LiveFrameMessage` goto, and `BoardDocument` round-trip of `orion-flow://` elements.
- Web (vitest): the stream rows' `screenKey`/`links`, the preview harness posting goto, `generateDesignFlow`/`getDesignFlowStatus` (plan → build claim once, key collision rename, two-batch split), and the instruction budget keeping the FLOW PLAN block whole.
- Connector: prompt and schema tests, and `validateTaskResult` accepting a valid plan and rejecting a bad one.
- Database: pgTAP for the `design_flows` RLS and RPCs (scratch-DB recipe in [[meld-local-setup]] memory, never `db reset`), and the enum parity check.
- By hand on this Mac: design "an onboarding flow based on my doc" with a doc open, check the plan used the doc's steps, ▶ through every main screen, open a "+more" chip, fold/expand, then link a GitHub repo and check the flows appear.

### Delivery order (for subagents)

Part 1 ships value on its own (old screens' buttons start working). Parts 2 and 3 can run in parallel after 1a.

1. **1a** stream fields (web + Mac decode) → then **1b** harness goto, **1c** goto in place, and **1d/1e** pure flow model + layout, in parallel.
2. **1f** flow card layer → **1g** placement.
3. **Part 2:** 2a migration → 2b connector, in parallel with 2c web → 2d Mac.
4. **Part 3:** 3a parse + Build prompt → 3b cards (needs 1f and 2a's `save_site_flows`).

One branch, one PR, stacked on PR #68's branch (`NicholasOdunsi/waly-keeps-working`). Rebase onto main once #68 merges. Do not merge without the owner.
