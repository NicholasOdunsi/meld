# Native Canvas Part 4: Waly on the new Canvas, implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Read `docs/superpowers/plans/2026-12-09-native-canvas-dispatch-guide.md` sections 3–4 first.

**Goal:** Waly draws straight onto the native board, knows exactly which shape or which element of a live app was circled, and does simple element edits by voice ("move this under the header", "make this button red", "remove this", "add a button here") without the AI agent. At the end the new Canvas becomes the default.

**Architecture:** (1) The web's Waly drawing layout (`waly-drawing-layout.ts` + `waly-drawing-elements.ts`) is ported to pure Swift, so a finished drawing task is turned into board elements by the Mac and added through `BoardStore.edit`. (2) Circling uses native hit-testing: board elements come from `BoardGeometry`, and elements inside a live frame or Build preview come from a new overlay call `elementsIn(rect)`. (3) The Waly action classifier gains an `edit_element` action with a small structured `edit` payload, which the Mac maps onto the Part 3 helper operations (or Part 2 tweaks for screens). Anything it can't map goes to the existing describe flow.

**Tech Stack:** Swift 6.2, SwiftUI, Swift Testing; TypeScript, zod, vitest (contracts, connector prompt, web).

**Depends on:** Part 3 merged. **Orchestrator refresh step:** re-read `apps/mac/Sources/Orion/Workspace/Waly/WalyDrawing.swift`, `WalyCapture.swift`, `WalyController.swift` and `apps/web/src/features/rooms/waly-action.ts` and adjust references.

## Global Constraints

- Everything from Parts 1–3.
- Waly drawing layout constants (must match the web exactly): node 240×120, column step 340, row step 210, title at (0,0) font 26, nodes start at y 64, node label font 18, edge label font 16, margin 80. Shapes: box → rectangle, decision → diamond, terminal → ellipse, note → rectangle with dashed stroke. Ids: title `waly-<taskId>:title`, node `waly-<taskId>:node:<id>`, edge `waly-<taskId>:edge:<from>:<to>`.
- A drawing is applied once per task id (the title id is the marker, the same as the web).
- New `edit_element` action confidence rule is the same as the other actions: under 0.7 → Waly asks first.
- Waly never runs an edit while the build is running (existing lock), and every voice edit is one undo step.

## File map

```
apps/mac/Sources/OrionAppCore/Canvas/WalyDrawingLayout.swift   4.1
apps/mac/Sources/Orion/Workspace/Waly/WalyDrawing.swift         4.1 (native path)
apps/web/src/features/native/native-board-handlers.ts           4.1 (+ walyDrawingResult)
packages/preview-edit/src/overlay.ts                            4.2 (+ elementsIn)
apps/mac/Sources/OrionAppCore/Canvas/BoardCircle.swift          4.2
apps/mac/Sources/Orion/Workspace/Waly/WalyCapture.swift         4.2
packages/contracts/src/waly-action.ts                           4.3
apps/connector/src/tasks/waly-action-prompt.ts                  4.3
apps/web/src/features/rooms/waly-action.ts                      4.3
apps/mac/Sources/OrionAppCore/Waly/WalyElementEdit.swift        4.3
apps/mac/Sources/Orion/Workspace/Waly/WalyElementEditor.swift   4.3
apps/mac/Sources/Orion/Canvas/NativeCanvas.swift                4.4 (default on)
```

---

### Task 4.1: Waly draws on the native board

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/WalyDrawingLayout.swift`
- Modify: `apps/web/src/features/native/native-board-handlers.ts` (+ test): add `walyDrawingResult(input: { roomId, taskId }) → JSON string` that returns `readWalyDrawing(roomId, taskId)` (from `apps/web/src/features/rooms/waly-drawing.ts`) as-is
- Modify: `apps/web/src/features/native/bridge.ts` (type), `apps/mac/Sources/Orion/Canvas/FrameModel+Board.swift` (`func walyDrawingResult(roomID:taskID:) async -> WalyDrawingFetch`)
- Modify: `apps/mac/Sources/Orion/Workspace/Waly/WalyDrawing.swift` (when `NativeCanvas.isOn`, poll `walyDrawingResult` and apply natively instead of `frame.applyWalyDrawing`)
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/WalyDrawingLayoutTests.swift`, `apps/mac/Tests/OrionTests/WalyControllerTests.swift` or a new `NativeWalyDrawingTests.swift`

**Interfaces:**
- Produces:

```swift
public struct WalyDrawingSpec: Decodable, Equatable, Sendable {
    public struct Node: Decodable, Equatable, Sendable { public let id: String; public let label: String; public let shape: String; public let column: Int; public let row: Int }
    public struct Edge: Decodable, Equatable, Sendable { public let from: String; public let to: String; public let label: String? }
    public let title: String
    public let nodes: [Node]
    public let edges: [Edge]
}

public enum WalyDrawingFetch: Equatable, Sendable { case pending, ready(WalyDrawingSpec), failed; public static func parse(_ json: String) -> WalyDrawingFetch }
// readWalyDrawing answers {status:"pending"}, {status:"ready", drawing} or, on any failure,
// {status:"error", message}. It never sends "failed", so "error" and anything unreadable → .failed.

public enum WalyDrawingLayout {
    public static func anchorID(taskID: String) -> String                       // "waly-<taskId>:title"
    /// Elements laid out from (0,0): title text, each node shape + its bound label text, each arrow bound to its nodes (+ label).
    public static func elements(taskID: String, drawing: WalyDrawingSpec, ids: BoardIDs) -> [BoardElement]
    /// Port of drawingPosition(): where to put a block of `size` near `origin` without overlapping `occupied`.
    public static func position(near origin: CGPoint, size: CGSize, occupied: [CGRect]) -> CGPoint
    /// elements(...) moved to position(...) given the existing board.
    public static func placed(taskID: String, drawing: WalyDrawingSpec, near: CGPoint, existing: [BoardElement], ids: BoardIDs) -> [BoardElement]
}
```

Rules for `elements`:
- Node boxes are placed relative to the smallest column and row in the drawing, as `drawingSkeleton` does: `x = (column − min column) × 340`, `y = 64 + (row − min row) × 210`, size 240×120. A drawing whose columns start at 2 still starts at x 0.
- Node label text: `BoardFactory.text` with `containerId` = node id, `textAlign: "center"`, `verticalAlign: "middle"`, fontSize 18, centred in the node box, and the node's `boundElements` lists it (`type: "text"`).
- Arrows go from the centre-right of the `from` node to the centre-left of the `to` node when `to.column > from.column`, bottom-centre → top-centre when `to.row > from.row`, otherwise centre → centre. Each gets `startBinding`/`endBinding` (`focus: 0, gap: 4`) and is added to both nodes' `boundElements` (`type: "arrow"`). An edge label is a text element with `containerId` = arrow id, fontSize 16, at the arrow's midpoint.
- Text sizes come from `BoardTextLayout`-equivalent maths, but pure: width = `max(1, longest line count) × fontSize × 0.6`, height = `lines × fontSize × 1.25`. A pure approximation is fine here because Excalidraw re-measures on load.

Behaviour (`WalyDrawing.draw` with native on): the same messages as today ("Drawing on Canvas…", pill "Added your drawing to Canvas", the same failure copy). Poll every 1.5 s up to the same 150 s. When `.ready`, if the board doesn't yet contain `anchorID`, `store.edit { $0.append(contentsOf: placed(...near: centre of the current view...)) }`, then fit the camera to the new elements. The store is `frame.boardStore(for: roomID)`.

- [ ] **Step 1: Failing tests**: a 3-node, 2-edge drawing → 1 title + 3 shapes + 3 labels + 2 arrows; ids as specified; the decision node is a diamond; the note is dashed; bindings and boundElements are consistent both ways; `position` with no occupied returns origin, with a blocker returns the closest free candidate (copy the cases from `apps/web/src/features/canvas-excalidraw/waly-drawing-layout.test.ts` one for one); `WalyDrawingFetch.parse` for ready, pending, `{"status":"error","message":"…"}` (→ `.failed`) and garbage (→ `.failed`); a drawing whose columns start at 2 still starts at x 0. Also a test that applying the same task twice adds the elements once.
- [ ] **Step 2–4:** implement, run, then by eye: say "draw the sign-up flow" with native on, take a screenshot, and open the same board on the website to confirm it renders there too.
- [ ] **Step 5: Commit** — `git commit -m "Waly draws on the native Canvas"`.

---

### Task 4.2: Circle exactly what you mean

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/BoardCircle.swift`
- Modify: `packages/preview-edit/src/overlay.ts`, `overlay-core.ts` (+ tests): `window.__orionPreviewEdit.elementsIn(rect)`
- Modify: `apps/mac/Sources/Orion/Canvas/Live/LiveScreenView.swift` (the same `elementsIn` for live screens: inject a tiny script that runs the same pure function from a bundled copy, or reuse the `overlay.js` bundle in the live web view with pick UI disabled)
- Modify: `apps/mac/Sources/Orion/Workspace/Waly/WalyCapture.swift` (when the circle lands on a native Canvas pane, use `BoardCircle`)
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/BoardCircleTests.swift`, preview-edit vitest

**Interfaces:**
- TS: `export function elementsIn(root: Element, win: Window, rect: {x:number;y:number;width:number;height:number}, limit = 5): { path: number[]; tag: string; label: string; coverage: number }[]`, returning pickable elements whose box overlaps the rect, ranked by how much of the circle they fill (`coverage` = overlap area / rect area), smallest sufficient element first (overlap ≥ 0.5 of the element's own area). Max 5.
- Swift:

```swift
public struct CircledThing: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case shape(id: String), screen(id: String), starPreview(taskID: String), pageElement(path: [Int], src: String?) }
    public let kind: Kind
    public let description: String   // plain words for the AI, e.g. "a rectangle labelled “Sign in”"
}
public enum BoardCircle {
    /// Board elements whose bounds overlap the circle's bounds (scene units), topmost first, max 5.
    public static func shapes(in sceneRect: CGRect, elements: [BoardElement]) -> [CircledThing]
    public static func describe(_ element: BoardElement, in elements: [BoardElement]) -> String
}
```

`describe` wording: rectangle/ellipse/diamond → "a rectangle" / "an ellipse" / "a diamond", plus ` labelled “<text>”` when a text element has it as `containerId`; text → `text “<first 60 chars>”`; arrow → "an arrow from <start desc> to <end desc>" (one level deep); frame → `the “<name>” area`; screen → `the screen “<name from stream or id>”`; image → "a picture"; pen → "a drawing".

Behaviour: when the circle's centre is over a live screen or a Star preview on the native board, ask that web view for `elementsIn` (convert the rect into the page's CSS pixels: subtract the frame origin, divide by zoom), then resolve the top result's `src` by selecting it (Part 3's `source(forPath:)`). The request Waly sends keeps today's format and adds a line `Circled: <description>` per thing (max 3). The PNG snapshot is still attached as today.

- [ ] Steps: failing tests (shape ranking and descriptions on the Part 1 fixture board; TS `elementsIn` ranking with a jsdom layout stub) → implement → by eye: circle a shape, a screen element and a preview element; check the logged request in `WalyDebugLog` → commit `"Waly: native circling on the Canvas"`.

---

### Task 4.3: "Move this under the header": voice edits

**Files:**
- Modify: `packages/contracts/src/waly-action.ts` (+ test)
- Modify: `apps/connector/src/tasks/waly-action-prompt.ts` (+ its test)
- Modify: `apps/web/src/features/rooms/waly-action.ts` (+ test), `apps/web/src/features/native/bridge.ts` (`WalyActionResult` type)
- Create: `apps/mac/Sources/OrionAppCore/Waly/WalyElementEdit.swift`
- Create: `apps/mac/Sources/Orion/Workspace/Waly/WalyElementEditor.swift`
- Modify: `apps/mac/Sources/Orion/Frame/FrameCommanding.swift` (`WalyActionChoice` gains `.editElement(WalyElementEdit, confirm: Bool)`), `WalyController`/`WorkspaceScreen` send path
- Test: contracts, connector, web and Swift tests listed in the steps

**Interfaces:**
- Contracts: `WalyActionSchema` adds `"edit_element"`. `WalyActionResultSchema` adds

```ts
edit: z.object({
  kind: z.enum(["remove", "insert", "move", "text", "color", "backgroundColor", "fontSize", "addClasses", "removeClasses"]),
  value: z.string().max(200).nullish(),          // text, colour (#rrggbb), size (px number), classes (space separated)
  snippet: z.enum(["text", "box", "image", "button"]).nullish(),
  position: z.enum(["before", "after", "inside-start", "inside-end"]).nullish(),
}).strict().nullish(),
```

  with a `refine` saying `edit` is present exactly when `action === "edit_element"`, and that `move` needs `position`, `insert` needs `snippet`, and text/colour/size/classes need `value`.
- Connector prompt: add one bullet describing `edit_element` ("the person wants to change, move, add or remove a specific element they circled in a running app or screen") and the `edit` fields, with three examples: "make this red" → `color #ef4444`, "move this under the header" (two things circled: first is what, second is where) → `move` `after`, "get rid of this" → `remove`. The prompt receives the `Circled:` lines from 4.2 in `context`.
- Swift: `public struct WalyElementEdit: Equatable, Sendable { kind, value, snippet, position }` with `static func parse(_ fields: [String: Any]) -> WalyElementEdit?`, plus a `WalyElementEditor` that applies it:
  - Target = the first `CircledThing` of kind `.pageElement` (Build preview) or a live screen element. For `move`, the destination = the second circled thing.
  - Build preview → `PreviewEditor` requests from Part 3 (`.remove`, `.insert`, `.move`, `.tweak(field:value:)`, `.setClasses`).
  - Live screen → `LiveScreenSession.tweak` (text/colour/backgroundColor/fontSize only; other kinds fall back).
  - Anything else (no element circled, a refused op, a board shape) → fall back to the existing describe/design flow with the transcript, exactly as `.editScreen` does today.
  - Replies: success → pill **"Done"**; refused → bubble with the Part 3 reason text, then **"Want me to ask Orion to do it instead?"** (a yes/no question like today's `walyQuestion`).

- [ ] Steps: failing contract tests (valid/invalid combos) → failing connector prompt snapshot test update → failing web test (`routeWalyAction` passes `edit` through) → failing Swift tests (`WalyActionChoice.parse` for `edit_element`; editor maps each kind to the right request with a fake `PreviewEditor` runner; fallback paths) → implement → by eye: three voice edits on a Build Star → commit `"Waly: voice edits on circled elements"`.

Note for the orchestrator: this task changes `packages/contracts` and the connector. The connector ships to the owner's Mac separately, so check how connector releases go out (`docs/runbooks/orion-mac.md`, connector section) and include the connector release in the Part 4 PR notes.

---

### Task 4.4: Make the new Canvas the default, and final acceptance

**Files:**
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift` (`isOn` reads the key when set, **true** when it was never set), `apps/mac/Sources/Orion/App/*` (register the default once at launch with `UserDefaults.standard.register(defaults: [NativeCanvas.defaultsKey: true])`)
- Modify: `apps/mac/Tests/OrionTests/Canvas/NativeCanvasWiringTests.swift` (default case)
- Modify: `docs/runbooks/orion-mac.md` (Part 4 checklist + "how to switch back")

- [ ] **Step 1: Failing test**: with the key removed, `NativeCanvas.isOn == true`. With it set to false, `false`.
- [ ] **Step 2: Implement.**
- [ ] **Step 3: Runbook**:

```markdown
## Native Canvas, Part 4 (Waly) and default switch

1. A fresh install opens the new Canvas without touching Settings.
2. "Draw the onboarding flow" adds a labelled flow chart near the middle of the view, once, and the website shows it too.
3. Circle a rectangle and say "what is this?": Waly's request lists the rectangle and its label.
4. On a Build preview: circle a button, "make this red" → it turns red, Done pill, ⌘Z / Undo in the panel reverts.
5. Circle a card then the header, "move this under the header" → the card moves; the file changed.
6. Circle something inside a .map() list, "remove this" → Waly explains it can't and offers to ask Orion.
7. Settings → turn "Use the new Canvas" off → the old Canvas comes back; on again → the new one.
```

- [ ] **Step 4: Full regression.** Re-run the Part 1, 2 and 3 checklists quickly with the owner, run `swift test`, `swift build -c release`, and the web suites (`pnpm test`).
- [ ] **Step 5: Commit** — `git commit -m "Native Canvas on by default"` and open the Part 4 PR. Tell the owner that merging deploys the web and database changes (about 5 minutes after CI) and that the Mac app updates through its normal release.
