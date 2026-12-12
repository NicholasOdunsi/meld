# Native Canvas Part 2: live frames, implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Read `docs/superpowers/plans/2026-12-09-native-canvas-dispatch-guide.md` sections 3–4 first.

**Goal:** On the native board, screens wake up when double-clicked (with native Tweak and Code panels), pasted code becomes a screen, a Build Star's running app shows inside its Star area with the native edit panel, and **Sizes** shows the live app as phone, tablet and desktop side by side.

**Architecture:** The hidden web page becomes the **live engine**: it resolves a screen's source, compiles it with the existing inline compiler, inspects and applies tweaks with `@meld/screen-runtime/edit`, and saves versions with the existing server actions. It is a new module next to the board handlers. Swift shows the compiled document in its own `WKWebView` over the screen's frame, forwards the in-frame bridge messages, and draws every panel natively. Build previews reuse `BuildPreview`, `CanvasLivePreview` and `PreviewEditor` unchanged and only gain a native panel and native positioning.

**Tech Stack:** Swift 6.2, SwiftUI, AppKit, WebKit, Swift Testing; TypeScript, zod, vitest, `@meld/screen-runtime`.

**Depends on:** Part 1 merged into `native-canvas/part-1` (or `main`). **Orchestrator refresh step:** before dispatching, run `git diff <part-1 base>..native-canvas/part-1 --stat` and fix any file or line reference below that moved.

## Global Constraints

- Everything from Part 1's Global Constraints.
- One live screen at a time. Esc, clicking empty board, or opening another screen puts it back to sleep.
- In-frame messages are the existing protocol: frame → host `source: "orion-frame"` with `type` ∈ `ready, picked, deselected, stuck, escape, error, goto, snapshot, zoom, pinch, history`; host → frame `source: "orion-host"` with `type` ∈ `pick-mode, select-element, clear-selection, snapshot` (see `packages/screen-runtime/src/runtime/bridge.ts` and `apps/web/src/features/canvas-excalidraw/live/live-messages.ts`).
- Tweak fields (exact list and order): `text, color, backgroundColor, fontSize, fontWeight, fontFamily, padding, gap, borderRadius, width, height` (`packages/screen-runtime/src/edit/types.ts`).
- A live screen saves **one** new version when it goes back to sleep, or after 2 s without changes (same rule as the web).
- Sizes: phone 390×844, tablet 834×1112, desktop 1440×900.
- Copy is exact as written in each task.

## File map

```
apps/web/src/features/native/
  native-live-engine.ts (+ .test.ts)      2.1  sessions: open, inspect, tweak, history, code, close, paste
apps/mac/Sources/OrionAppCore/Canvas/
  LiveFrameMessage.swift                  2.2  decode orion-frame messages
  PreviewSizes.swift                      2.7  size frames for a Star
apps/mac/Sources/Orion/Canvas/Live/
  LiveEngine.swift                        2.2  Swift side of the engine calls (FrameModel extension)
  LiveScreenSession.swift                 2.2  @Observable state of the one live screen
  LiveScreenView.swift                    2.2  WKWebView host + message forwarder
  BoardScreenPictures.swift               2.2  pictures for board-only screens
  TweakPanel.swift                        2.3
  CodePanel.swift, CodeTextView.swift     2.4
  PasteCodeSheet.swift                    2.5
  StarPreviewLayer.swift                  2.6  build previews on the native board
  PreviewEditPanel.swift                  2.6  native port of preview-edit-panel.tsx
  SizesLayer.swift                        2.7
```

---

### Task 2.1: The live engine in the page

**Files:**
- Create: `apps/web/src/features/native/native-live-engine.ts`, `native-live-engine.test.ts`
- Modify: `apps/web/src/features/native/bridge.ts` (add `live?: LiveEngineHandlers` to `StreamHandlers`)
- Modify: `apps/web/src/features/native/native-stream-bridge.tsx` (register `live: createLiveEngine(roomId, liveDeps)`)

**Read first:** `apps/web/src/features/canvas-excalidraw/live/live-controller.ts` (save timing and version rules), `live-source.ts` (`resolveLiveSource`), `inline-compiler.ts` (`createInlineCompiler`), `draft-history.ts`, `packages/screen-runtime/src/edit/index.ts` (`inspectElement`, `applyTweak`), `apps/web/src/features/design/canvas-screen-source.ts` (`readScreenSource`, `saveScreenVersion`), `apps/web/src/features/canvas-excalidraw/paste/create-pasted-screen.ts`.

**Interfaces:**
- Produces (TypeScript, every method takes `unknown`, validates with zod, checks `roomId`, and resolves to a JSON **string**):

```ts
export type LiveEngineHandlers = {
  // boardScreenId is the id in the board link, e.g. "ds-<uuid>" or a board-only id.
  open(input: { roomId: string; boardScreenId: string; boardHtml?: string }): Promise<string>;
  //  → { status: "ok", session: string, document: string, kind: "html" | "react", files: Record<string,string>, entry: string, editable: boolean }
  //  | { status: "error", message: string }
  inspect(input: { session: string; src: string }): Promise<string>;
  //  → { status: "ok", fields: Record<Field, FieldState> | null, label: string }
  tweak(input: { session: string; src: string; tweak: { field: Field; value: string; index?: number } }): Promise<string>;
  //  → { status: "ok", document: string, canUndo: boolean, canRedo: boolean } | { status: "blocked", reason: "not-found" | "not-literal" }
  history(input: { session: string; direction: "undo" | "redo" }): Promise<string>;
  //  → { status: "ok", document: string, canUndo: boolean, canRedo: boolean } | { status: "error", message: string }
  setCode(input: { session: string; files: Record<string, string> }): Promise<string>;
  //  → { status: "ok", document: string } | { status: "compile-error", errors: string[] }
  close(input: { session: string }): Promise<string>;
  //  → { status: "saved", versionId: string } | { status: "unchanged" } | { status: "conflict" } | { status: "error", message: string }
  paste(input: { roomId: string; name: string; code: string; formFactor: "phone" | "tablet" | "desktop" }): Promise<string>;
  //  → { status: "created", boardScreenId: string, width: number, height: number } | { status: "error", message: string }
};
export function createLiveEngine(roomId: string, deps: LiveEngineDeps): LiveEngineHandlers;
```

- `LiveEngineDeps` = `{ readSource, saveScreenVersion, loadLegacy, createPastedScreen deps, compiler: ScreenCompiler, now: () => number }`. Inject all of them so the test runs without a network.

Rules:
- Session ids are `crypto.randomUUID()`. At most 4 sessions are kept (oldest dropped). Unknown session → `{status:"error", message:"This screen isn't open any more."}`.
- `open` uses `resolveLiveSource` (board-only screens pass their stored HTML as `boardHtml`). It compiles with the injected compiler in **live mode** (element tags on), so `picked` messages carry `data-orion-src`.
- `tweak` applies to the session's draft files, recompiles, and pushes the draft history entry. It does **not** save. A save is scheduled 2 s after the last tweak, using the same `saveScreenVersion({ screenId, baseVersionId, files })` call `live-controller.ts` uses, and runs from a `setTimeout` inside the engine. `close` saves immediately if anything changed.
- Board-only screens (no design screen behind them) are converted the way `resolveLiveSource` + `readBoardConversion` already do, or opened read-only (`editable: false`) when they can't be.
- `paste` reuses `detectScreenKind` (`apps/web/src/features/canvas-excalidraw/paste/detect-kind.ts`), `paste-source.ts` and `createPastedScreen` (`paste/create-pasted-screen.ts`), and returns the board id from `boardScreenId(screenId)` (`board-screen-id.ts`, which lower-cases it: `ds-<uuid>`) and the frame size from `frameSizeForFormFactor` (exported by `@meld/prototype`).

- [ ] **Step 1: Write the failing tests** (`native-live-engine.test.ts`). Cover at least:
  1. `open` on a versioned React source returns `status: "ok"`, `kind: "react"`, a document containing `data-orion-src`, and `editable: true`.
  2. `open` for another room → `{ status: "error" }` with no deps called.
  3. `inspect` then `tweak` (`{ field: "text", value: "Hello" }`) returns a document containing `Hello`, `canUndo: true`.
  4. `tweak` on a computed value → `{ status: "blocked", reason: "not-literal" }`.
  5. `history` undo returns the original text and `canRedo: true`.
  6. Two tweaks within 2 s then 2 s idle → exactly one `saveScreenVersion` call (use `vi.useFakeTimers()`).
  7. `close` after a tweak saves once and returns `saved`; `close` with no change returns `unchanged`.
  8. `setCode` with broken TSX returns `compile-error` with a non-empty `errors`.
  9. `paste` of a small React component returns `created` with `boardScreenId` starting `ds-` and phone size `390×844`.
  10. Unknown session → the exact message "This screen isn't open any more."

Use a fake compiler: `{ compile: async ({ files }) => ({ ok: true, document: "<html>" + Object.values(files).join("") + "</html>" }) }`, plus one real `createInlineCompiler()` test for case 1 so tagging is really checked.

- [ ] **Step 2: Run** — `pnpm --filter @meld/web test -- native-live-engine` → fails.
- [ ] **Step 3: Implement** `native-live-engine.ts` to the interface. Keep it under 300 lines. Split pure helpers into `native-live-session.ts` if it grows.
- [ ] **Step 4: Register** it in `native-stream-bridge.tsx` inside the `registerStreamHandler({...})` call as `live: createLiveEngine(roomId, { readSource: readScreenSource, saveScreenVersion, loadLegacy: <same function live-controller uses>, compiler: createInlineCompiler(), paste: <createPastedScreen deps as paste-dialog uses them>, now: Date.now })`, and add `live?: LiveEngineHandlers` to `StreamHandlers` in `bridge.ts`.
- [ ] **Step 5: Verify** — vitest (10+ pass), `pnpm --filter @meld/web typecheck`, `pnpm --filter @meld/web lint`.
- [ ] **Step 6: Commit** — `git commit -m "Native Canvas: live screen engine for the Mac board"`.

---

### Task 2.2: Wake a screen up on the board

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/LiveFrameMessage.swift`
- Create: `apps/mac/Sources/Orion/Canvas/Live/LiveEngine.swift`, `LiveScreenSession.swift`, `LiveScreenView.swift`, `BoardScreenPictures.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift` (live layer above the Canvas, below the event catcher only where there's no live frame)
- Modify: `apps/mac/Sources/Orion/Canvas/BoardInteraction+Select.swift` (double-click on an embeddable → `onOpenScreen`)
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift` (`NativeCanvasHost` passes board-only screen pictures)
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/LiveFrameMessageTests.swift`, `apps/mac/Tests/OrionTests/Canvas/LiveScreenSessionTests.swift`

**Interfaces:**
- Produces:
  - `public enum LiveFrameMessage: Equatable, Sendable { case ready, picked(src: String, label: String, epoch: Int), deselected, stuck, escape, error(String), goto(String), history(undo: Bool); public init?(body: Any) }`. It ignores anything whose `source` isn't `"orion-frame"` and anything malformed, with the same length limits as `live-messages.ts`.
  - `@MainActor protocol LiveEngine: AnyObject` with `liveOpen(roomID:boardScreenID:boardHTML:) async -> LiveOpenResult`, `liveInspect(session:src:) async -> LiveInspectResult`, `liveTweak(session:src:field:value:index:) async -> LiveTweakResult`, `liveHistory(session:undo:) async -> LiveTweakResult`, `liveSetCode(session:files:) async -> LiveCodeResult`, `liveClose(session:) async -> LiveCloseResult`, `livePaste(roomID:name:code:formFactor:) async -> LivePasteResult`. All results are small `Decodable` enums parsed from the JSON strings in Task 2.1, and `FrameModel` conforms via `commander.callString("return await window.__orionStream?.live?.open({...}) ?? null;", …)`. Put the result types in `OrionAppCore/Canvas/LiveResults.swift` with parse tests.
  - `@MainActor @Observable final class LiveScreenSession` holding `elementID` (board element), `session`, `document`, `kind`, `files`, `editable`, `picked: (src: String, label: String)?`, `fields`, `canUndo`, `canRedo`, `state: .opening | .live | .stuck | .failed(String)`, and methods `open`, `receive(_ message: LiveFrameMessage)`, `tweak(field:value:index:)`, `undo()`, `redo()`, `setCode(_:)`, `close() async`.
  - `struct LiveScreenView: NSViewRepresentable`: a `WKWebView` with a non-persistent data store, JavaScript on, no navigation outside `about:blank`/data, `loadHTMLString(document, baseURL: nil)` whenever `document` changes, and a `WKUserScript` at document start that forwards frame messages:

```js
window.addEventListener('message', (event) => {
  const data = event.data;
  if (data && data.source === 'orion-frame') window.webkit.messageHandlers.orionLive.postMessage(data);
});
```

  Host → frame commands run `window.postMessage({source:'orion-host', type:'pick-mode', on:true}, '*')` (match the exact fields `live-controller.ts` sends for `pick-mode`, `select-element` and `clear-selection`).
  - `@MainActor @Observable final class BoardScreenPictures`: `image(for screen: BoardScreen) -> NSImage?`, rendering `screen.html` with `ScreenSnapshotter.render(html:size:growsTo:)` once per `id:rev`, cached in memory.

Behaviour and copy:
- Double-click a screen frame (Select tool) → it becomes live: a 2 pt `OrionColorRole.focus` outline, the web view placed at `camera.toView(frame box)` with its content scaled by `camera.zoom` (`webView.pageZoom = zoom`, view size = frame size × zoom). While live, pick mode is on, so clicking inside the page selects an element (`picked`) instead of using it. A small pill above the frame says **"Live · click something to tweak it"** and has a **Use it** toggle that turns pick mode off so buttons work.
- `stuck` → overlay over the frame: **"This screen stopped responding"** with **Reload** (re-open the session).
- `error` → a pill **"This screen hit an error: <first 120 chars>"**.
- Esc in the frame (`escape` message), Esc on the board, or clicking empty board → `close()`; the frame goes back to its picture (refresh the picture from the closed document for design screens via `ScreenCardStore` on the next stream update).
- Panning or zooming the board moves and scales the live web view with it, every frame (it reads `store.camera` in `body`).

- [ ] **Step 1: Write the failing tests** — `LiveFrameMessageTests` (each type decodes; wrong source → nil; oversize label → nil); `LiveResults` parse tests (ok/error for every result); `LiveScreenSessionTests` with a `FakeLiveEngine`: open → `.live` with document; `picked` → calls inspect and fills `fields`; `tweak` replaces `document` and sets `canUndo`; `stuck` → `.stuck`; `close` calls `liveClose` once.
- [ ] **Step 2: Run to confirm failure.**
- [ ] **Step 3: Implement** to the interfaces. `LiveScreenView`'s coordinator owns the `WKScriptMessageHandler` and forwards decoded `LiveFrameMessage`s to the session on the main actor. Use a weak reference to the session.
- [ ] **Step 4: Run** the new tests and the full suite. Then by eye: open a design screen, a pasted React screen and an old board-only screen, pick an element, press Esc, and attach screenshots.
- [ ] **Step 5: Commit** — `git commit -m "Native Canvas: wake screens up on the board"`.

---

### Task 2.3: Native Tweak panel

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/Live/TweakPanel.swift`, `TweakFieldRow.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/Chrome/BoardChrome.swift` (show `TweakPanel` instead of `ShapePanel` while a screen is live)
- Test: `apps/mac/Tests/OrionTests/Canvas/TweakPanelModelTests.swift`

**Interfaces:**
- Consumes: `LiveScreenSession` (2.2)
- Produces: `struct TweakPanelModel { init(fields: [String: FieldState]?, label: String); rows: [Row] }`, where `Row` is `.text(index: Int, value: String)`, `.colour(field: String, value: String?)`, `.number(field: String, value: String?, unit: String)`, `.weight(String?)`, `.family(String?)`, `.readOnly(field: String)`, in the field order from Global Constraints. Then `struct TweakPanel: View { init(session: LiveScreenSession) }`.

Layout and copy (same header language as the Part 1 shape panel, width 240, right edge):
- Title: the picked element's label (e.g. "Button · Sign in"). Under it, when the element can't be edited: **"This one is built from code, so it can't be changed here."** with **Describe to Orion**.
- Sections: **Text** (one field per run, max 8), **Colour** (Text colour, Background: swatches + `ColorPicker`), **Type** (Size stepper px, Weight menu 400/500/600/700, Font menu: the families `FAMILY_STACKS` in `packages/screen-runtime/src/edit/style.ts` lists), **Spacing** (Padding, Gap), **Shape** (Corner radius, Width, Height).
- Footer: **Undo**, **Redo**, and a text box **"Tell Orion what to change"** + **Send**. Send calls the existing Waly design route `frame.startWalyDesign(roomID:instruction:name:screenID:)` (it calls `__orionStream.designScreen`; check with `grep -n "designScreen" apps/mac/Sources/Orion/Frame/FrameModel.swift`) with `name: nil` and `screenID` = the design screen id (the board id without its `ds-` prefix), then shows the pill **"Sent to Orion"**.
- Number fields commit on Return/blur, never per keystroke. Each commit is one `session.tweak(...)`.
- After a tweak, re-select the same element in the frame (`select-element` with the same `src`) so the panel stays.

- [ ] **Step 1: Failing tests** for `TweakPanelModel`: field order; three text runs → three `.text` rows; non-editable field → `.readOnly`; nil fields → empty rows.
- [ ] **Step 2–4:** implement, run, screenshot a heading, a button and a computed value.
- [ ] **Step 5: Commit** — `git commit -m "Native Canvas: native Tweak panel for live screens"`.

---

### Task 2.4: Native Code panel

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/Live/CodePanel.swift`, `CodeTextView.swift`, `CodeHighlighter.swift` (pure: `OrionAppCore/Canvas/CodeHighlighter.swift`)
- Modify: `TweakPanel.swift` (header gains a segmented **Tweak | Code** switch)
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/CodeHighlighterTests.swift`, `apps/mac/Tests/OrionTests/Canvas/CodePanelTests.swift`

**Interfaces:**
- Produces: `public enum CodeHighlighter { static func tokens(in source: String, kind: String) -> [CodeToken] }` where `CodeToken { range: Range<String.Index>; kind: .keyword | .string | .comment | .number | .tag | .attribute }`. Regex-based is enough: JS/TSX keywords, strings (`'`, `"`, backtick), `//` and `/* */` comments, numbers, JSX/HTML tag names and attribute names. Also `struct CodeTextView: NSViewRepresentable` (NSTextView, monospaced 12 pt, no smart quotes/dashes/substitutions, undo on), `struct CodePanel: View { init(session: LiveScreenSession) }`.

Behaviour and copy:
- File tabs when `files.count > 1` (entry first).
- Edits are sent 600 ms after typing stops via `session.setCode(files)`. Compile errors show under the editor in `OrionColorRole.danger`, the first 3 lines, prefixed **"Can't run this yet:"**. The live frame keeps the last good document.
- Buttons: **Copy** (current file to the pasteboard, pill "Copied") and **Download** (`NSSavePanel`, suggested name `<screen name>.tsx` for React or `.html`, for single-file screens; a `.zip` isn't needed: multi-file screens download the entry file only and say **"Downloaded the main file."**).

- [ ] Steps: failing highlighter tests (keyword, string with escaped quote, comment, JSX tag) → implement → panel test with a fake engine (typing then 600 ms → one `liveSetCode`) → screenshots → commit `"Native Canvas: native Code panel"`.

---

### Task 2.5: Paste code onto the board

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/Live/PasteCodeSheet.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/Chrome/CanvasDock.swift` (a **Code** button after Image, icon `OrionIcon.code`, added through the Phosphor generator as `code: "code"`, tooltip "Paste code")
- Test: `apps/mac/Tests/OrionTests/Canvas/PasteCodeTests.swift`

**Behaviour and copy:**
- The sheet uses the in-window `OrionDialog` style (see `apps/mac/Sources/Orion/Frame/OrionDialog.swift`). Title **"Paste code"**. Fields: **Name** (default "Pasted screen"), a code editor (`CodeTextView`, 320 pt tall), and **Phone | Tablet | Desktop** (default Phone). Hint under the editor: **"React (with Tailwind and Lucide icons) or plain HTML."** Buttons **Cancel** and **Add to Canvas** (disabled while empty).
- **Add to Canvas** → `livePaste` → on `created`, add `BoardFactory.screenFrame(screenID: boardScreenId, rect:)` to the right of all content (80 pt gap, top aligned with the content's top), select it, fit the camera to it, and open it live straight away. On error, show the message in the sheet in `danger` colour and keep the sheet open.

- [ ] Steps: failing test with a fake engine (placement to the right of existing content; error keeps sheet state) → implement → screenshot → commit `"Native Canvas: paste code as a screen"`.

---

### Task 2.6: Build previews inside Star areas, with the native edit panel

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/Live/StarPreviewLayer.swift`, `PreviewEditPanel.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvasView.swift` (add `StarPreviewLayer`)
- Modify: `apps/mac/Sources/Orion/Canvas/NativeCanvas.swift` (pass `frame` dependencies into the layer)
- Test: `apps/mac/Tests/OrionTests/Canvas/StarPreviewLayerTests.swift`

**Read first:** all of `apps/mac/Sources/Orion/Project/CanvasBoard.swift` (how previews are started, focused, made interactive, and how `PreviewEditor` is driven), `CanvasLivePreview.swift`, `PreviewEditor.swift` (`selection`, `handle(_:)`, `toggle(_:)`, `stop()`), and `apps/web/src/features/canvas-excalidraw/preview-edit/preview-edit-panel.tsx` (the panel being ported).

**What changes:** today `CanvasBoard` asks the web board where each Star area is (`window.__orionBoard.previewFrame`) on a polling loop. On the native board the position is known directly: the Star area is the frame element with id `star-section-<taskId>`, and its view rect is `store.camera.toView(BoardGeometry.box(of: frame)).insetBy(dx: 2 * zoom, dy: 2 * zoom)`.

**Interfaces:**
- Produces: `struct StarPreviewLayer: View { init(store: BoardStore, frame: FrameModel) }` and `struct PreviewEditPanel: View { init(editor: PreviewEditor) }`, plus a pure helper `func starPreviewRects(elements:camera:running:) -> [String: CGRect]` (taskId → view rect, only for Stars with a running preview) with tests.

Behaviour and copy (unchanged from today unless stated):
- For each Star area whose Build preview is running (`frame.buildPreview.runningURL(for: taskId) != nil`), show `CanvasLivePreview` in the rect above. Hide it while its rect is smaller than 120×80 pt on screen; a placeholder label **"Zoom in to use the preview"** shows instead.
- The frame header (drawn by the layer above the Star area's top edge) has the globe button (open in browser, existing behaviour) and a pencil toggle (**"Edit preview"**, existing `PreviewEditor.toggle`).
- `PreviewEditPanel` replaces the web panel: title **"Edit preview"**, the same field rows as `TweakPanel` (reuse `TweakFieldRow` from 2.3), the locked/reason banner text from `PreviewEditor.Selection.locked`/`reason`, **Undo**, **Redo**, **"Tell Orion what to change"** + **Send**, and a close button. Every control calls `editor.handle(.tweak(...))`, `.undo`, `.redo`, `.describe(text)` or `.close`.
- The web-board exchange (`needsBoardExchange`, `exchange`, `snapshotJSON`) is not called on the native board.

- [ ] Steps: failing tests for `starPreviewRects` (camera maths, inset, tiny rect hidden) → implement → run a Build Star preview live and edit a heading → screenshots → commit `"Native Canvas: build previews and the edit panel on the native board"`.

---

### Task 2.7: Sizes (phone, tablet, desktop side by side)

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/PreviewSizes.swift`
- Create: `apps/mac/Sources/Orion/Canvas/Live/SizesLayer.swift`
- Modify: `StarPreviewLayer.swift` (header gets a **Sizes** toggle)
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/PreviewSizesTests.swift`, `apps/mac/Tests/OrionTests/Canvas/SizesLayerTests.swift`

**Interfaces:**
- Produces:
  - `public enum PreviewSizes { static let widths: [(name: String, size: CGSize)] = [("Phone", 390×844), ("Tablet", 834×1112), ("Desktop", 1440×900)]; static func frames(for star: BoardElement, ids: BoardIDs) -> [BoardElement]; static func existing(for taskID: String, in: [BoardElement]) -> [BoardElement] }`
  - `frames(for:)` lays the three frames out in a row starting 80 pt to the right of the Star area, top-aligned, 80 pt apart. Each frame: `BoardFactory.frame(rect:name:)` named "Phone", "Tablet" or "Desktop", with `customData = ["orionPreviewOf": .string(taskId), "orionPreviewWidth": .int(width)]`.

Behaviour and copy:
- **Sizes** on: add the three frames (one undo step) and move the camera to fit the Star area plus the three frames. Each size frame shows the same running URL in its own `CanvasLivePreview`, rendered at the frame's true width and scaled by zoom, so the app's responsive layout really switches.
- **Sizes** off: remove those three frames (one undo step).
- If the preview isn't running, the toggle is disabled with the tooltip **"Start the preview first"**.
- Editing works in any of the four previews. After a code change the dev server reloads all of them; no extra work is needed.

- [ ] Steps: failing layout tests (positions, names, customData, `existing` finds them, toggling twice leaves the board unchanged) → implement → screenshot four live previews → commit `"Native Canvas: Sizes shows phone, tablet and desktop together"`.

---

### Task 2.8: Part 2 acceptance

**Files:**
- Modify: `docs/runbooks/orion-mac.md` (add the checklist below)

- [ ] **Step 1: Add the checklist**

```markdown
## Native Canvas, Part 2 (live frames)

1. Double-click a design screen: it goes live with a blue outline; clicking selects an element; "Use it" makes buttons work.
2. Tweak text, colour, size, spacing and corners. The page updates each time; Undo and Redo work.
3. Leave it for 2 s, reopen it on the website: the change is there as one new version.
4. Code tab: edit, pause, and the page updates. Break the code: "Can't run this yet:" shows and the page keeps the last good version.
5. Paste a React component (Phone): it lands to the right, opens live, and survives relaunch.
6. A screen with an endless loop shows "This screen stopped responding" with Reload, and the board stays usable.
7. Build Star with a running preview: the app shows inside its Star area and follows pan and zoom.
8. Edit preview: pick a heading, change text and colour; the file changes on disk; Undo works.
9. Sizes: phone, tablet and desktop show next to the Star area, each with the right layout; Sizes off removes them.
```

- [ ] **Step 2: Walk it with the owner**, fix failures, then open the Part 2 PR from `native-canvas/part-2`.
- [ ] **Step 3: Commit** — `git commit -m "Runbook: Native Canvas Part 2 checks"`.
