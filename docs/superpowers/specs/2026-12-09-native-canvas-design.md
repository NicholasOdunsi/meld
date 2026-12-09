# Native Canvas: the Canvas rebuilt in Swift, with Onlook-style editing

Date: 2026-12-09 · Status: written for owner review · Mac app only (the web Canvas stays as it is)

Plans (one per part, each can be handed to agents task by task):

- `docs/superpowers/plans/2026-12-09-native-canvas-dispatch-guide.md` (read first: how agents are briefed and checked)
- `docs/superpowers/plans/2026-12-09-native-canvas-part-1-board.md`
- `docs/superpowers/plans/2026-12-09-native-canvas-part-2-live-frames.md`
- `docs/superpowers/plans/2026-12-09-native-canvas-part-3-visual-editing.md`
- `docs/superpowers/plans/2026-12-09-native-canvas-part-4-waly.md`

---

## Read this part first

### What changes for you

Today the Canvas in the Mac app is the website's Canvas shown inside the app. After this project it is drawn by the Mac app itself. It will feel like a real Mac tool: smooth trackpad zoom, instant selection, no "Canvas is still loading", and Waly can draw on it directly.

Your boards don't move anywhere. The new Canvas reads and saves the **same board** the website uses, so anything you drew before is still there, and the website still opens it.

It comes in four parts. Each part is usable when it lands.

**Part 1: The board.** Endless board with pan and zoom (trackpad, mouse, or the Hand tool). The same tools you have now, down the left edge with the same shortcuts: Select (V), Hand (H), Frame (F), Pen (P), Rectangle (R), Ellipse (O), Triangle (Y), Diamond (D), Line (L), Arrow (A), Text (T), Image (9), Eraser (E). Select, move, resize, delete, duplicate, undo and redo. The shape panel (stroke, fill, thickness) and zoom in the corner. Drop or paste a picture and it lands on the board (and in your Inspiration library). Screens and Star areas show up where they are now.

Until Part 2 is finished, the new Canvas is behind a switch in Settings, **"Use the new Canvas"**. Turned off, you get today's Canvas. Nothing is lost either way.

**Part 2: Live app frames.** Screens wake up when you double-click them, like now, with the Tweak and Code panels drawn natively. A Build Star's running app shows inside its Star area. New: **Sizes**. One click shows the same live app as phone, tablet and desktop side by side, all live.

**Part 3: Onlook-style editing.** While you're editing a live app:

- **Layers**: a list of everything on the page as a tree. Click a row to select that element.
- **Drag to move**: drag an element to a new spot (in the Layers list or on the page). The code changes to match.
- **Add**: drop in Text, a Box, an Image or a Button next to what you selected.
- **Remove**: delete the selected element.
- **Styles that know Tailwind**: see the element's classes as chips, add or remove them.
- **Brand**: your app's colours and fonts in one place. Change one and the whole app changes.
- **Pages**: every page of the app in a list. Click to go there.
- **Checkpoints**: every edit and every AI build saves a checkpoint first. "Go back to before" is one click.

**Part 4: Waly on the new Canvas.** Waly draws straight onto the board. Circle something while talking and Waly knows exactly which shape or which element of a live app you mean. Say "move this under the header" or "make this a card" and Waly does the simple ones itself and sends the bigger ones to the AI. At the end of Part 4 the new Canvas becomes the default.

### What it will not do

- Several people editing the same board at the same time.
- Change the website's Canvas. It keeps working as today and opens the same boards.
- Edit apps that aren't React (Vue, Svelte, Angular). They can still be previewed and described to the AI, as today.
- Commit to Git for you. Checkpoints are Orion's own "go back" history; committing stays separate.
- Turn the whole workspace into one board. That's the next project, the workspace redesign, and it builds on this.

### Decisions made for you (flagged so you can overrule them)

| Decision | Why |
|---|---|
| The new Canvas keeps the website's board format and saves through the website's existing save. | No data move, no database change, and the web and Mac stay in sync. The Mac app already talks to the website this way for chat and Waly. |
| Shapes are drawn with clean lines, not Excalidraw's hand-drawn wobble. | Orion's flat, pixel look. The wobble setting stays saved so the website still shows it as before. |
| The hard parts that already work in the website (turning screen code into a live page, rewriting code for a tweak) are reused, not rewritten in Swift. The Mac asks the website to do them. | Rewriting a code compiler in Swift would take longer than the whole Canvas and add bugs. The board, panels and tools (what you touch) are all Swift. |
| A picture you drop on the board is also saved to your Inspiration library. | That's the one place Orion already stores pictures safely. Today the website Canvas forgets pictures after a reload; this fixes that on the Mac. |
| "Use the new Canvas" starts **off** and turns **on by default** when Part 4 ships. The old Canvas stays as a fallback for a while after that. | You can try it early without risk. |
| Phone, tablet and desktop sizes are 390×844, 834×1112 and 1440×900. | Common device sizes and close to the ones screens already use. |
| Checkpoints are kept per build in Git's own storage, without making commits on your branch. | Survives app restarts, costs nothing, and never touches your branch history. |

---

## How it works (for the builders)

### The shape of it

```
┌────────────── Mac app (Swift) ──────────────┐        ┌──── hidden web page (already mounted) ────┐
│ NativeCanvasView  ── draws, tools, panels   │        │ native-stream-bridge.tsx                   │
│   BoardStore (@Observable, MainActor)       │ ─JS──▶ │  readBoard / saveBoard (server actions)    │
│     BoardDocument (OrionAppCore, pure)      │        │  liveScreen / screenTweak / screenCode     │
│     BoardHistory, BoardSync                 │ ◀────  │  (reuses canvas-excalidraw + screen-runtime)│
│ Live frames: WKWebView per live frame       │        └────────────────────────────────────────────┘
│ PreviewEditor + edit-helper.mjs (node)      │ ─────▶ build's own files on this Mac (Part 3 ops)
└─────────────────────────────────────────────┘
```

- **Pure logic lives in `OrionAppCore/Canvas/`** (no SwiftUI or AppKit imports): document model, geometry, camera, editing operations, history, save scheduling. It's unit-tested with Swift Testing.
- **Views live in `Orion/Canvas/`**: rendering, gestures, chrome, panels.
- **The web page is the engine for code work.** New handlers are added next to the existing ones in `apps/web/src/features/native/native-stream-bridge.tsx` and typed in `bridge.ts`. Swift calls them through `FrameCommanding` exactly as `startWalyDrawing` does today.
- **The build's code is edited by `edit-helper.mjs`** (`packages/preview-edit`), as live edit does today. Part 3 adds operations to it.

### The board format (must stay compatible)

Stored in `public.room_excalidraw_boards.document`: `{ "version": 1, "elements": [...], "screens": [...] }`, max 4,000,000 bytes, 5000 elements, 200 screens (see `apps/web/src/features/canvas-excalidraw/board-persistence.ts`). Saves go through `save_room_excalidraw_board(room, expected_revision, document)`, which answers `saved` or `conflict`.

Elements are Excalidraw elements. **The Swift model keeps every element as its raw JSON object and reads and writes typed fields through accessors.** Unknown fields and unknown types survive a round trip untouched. This is the main compatibility rule.

Types the native board draws and edits: `rectangle`, `ellipse`, `diamond`, `line` (a closed 4-point line is Orion's triangle), `arrow`, `freedraw`, `text`, `image`, `frame`, `embeddable`. Any other type is drawn as its bounding box with a dashed outline and can be moved but not otherwise edited.

Special elements:

- **Screen frame:** `embeddable` with `link = "orion-screen://<screenId>"`. `ds-<uuid>` ids are design screens. Their picture comes from `ScreenCardStore` (the Mac already receives their HTML). Other ids are board-only screens whose HTML is in `document.screens`.
- **Star area:** `frame` with `id = "star-section-<taskId lowercased>"`, `name` = Star title.
- **Image:** `image` with `customData.orionLibraryItemId = "<uuid>"` (new, Mac-written). `fileId` is set to the same uuid and `status` to `"saved"` so Excalidraw treats it as a normal image with a missing file.
- **Preview sizes (Part 2):** `frame` with `customData.orionPreviewOf = "<starTaskId>"` and `customData.orionPreviewWidth = 390 | 834 | 1440`.

Every edit to an element sets `version += 1`, a new random `versionNonce` (Int32 range), and `updated` = now in milliseconds. Deleted elements are removed from the saved array (the web does the same through `encodeBoard`).

### Units, by part

**Part 1 (board)**

| Unit | File(s) | Job |
|---|---|---|
| `BoardValue` | `OrionAppCore/Canvas/BoardValue.swift` | Any JSON value, lossless |
| `BoardElement` | `OrionAppCore/Canvas/BoardElement.swift` | Raw-backed element with typed accessors |
| `BoardDocument` | `OrionAppCore/Canvas/BoardDocument.swift` | Decode, validate, encode a whole board |
| `BoardCamera` | `OrionAppCore/Canvas/BoardCamera.swift` | Scene ⇄ view coordinates, zoom 0.01–30, fit |
| `BoardGeometry` | `OrionAppCore/Canvas/BoardGeometry.swift` | Bounds, rotation, hit-testing, marquee |
| `BoardEditing` | `OrionAppCore/Canvas/BoardEditing.swift`, `BoardFactory.swift` | Create, move, resize, delete, duplicate, order |
| `BoardHistory` | `OrionAppCore/Canvas/BoardHistory.swift` | Undo/redo |
| `BoardSyncPlan` | `OrionAppCore/Canvas/BoardSyncPlan.swift` | When to save, conflict state |
| Board bridge | `bridge.ts`, `native-stream-bridge.tsx`, `FrameCommanding`, `FrameModel` | Read and save a room's board |
| `BoardStore` | `Orion/Canvas/BoardStore.swift` | The one live board: document, selection, tool, history, sync |
| Renderer | `Orion/Canvas/BoardRenderer.swift`, `BoardTextLayout.swift` | Draw every element |
| Interaction | `Orion/Canvas/BoardInteraction*.swift`, `NativeCanvasView.swift` | Pointer tools, keyboard, text editing |
| Chrome | `Orion/Canvas/Chrome/*` | Dock, zoom control, shape panel |
| Images | `Orion/Canvas/BoardImages.swift` | Drop/paste → library upload → image element |
| Wiring | `WorkspaceScreen`, `ProjectScreen`, `OrionRootView` | Flag switch, Star/screen focus |

**Part 2 (live frames):** live screen frame host, native Tweak panel, native Code panel, Paste code dialog, Build preview inside Star areas, native Preview-edit panel, Sizes. A web "live engine" (`window.__orionStream.live`: `open`, `inspect`, `tweak`, `history`, `setCode`, `close`, `paste`).

**Part 3 (visual editing):** overlay `tree` message + Layers panel; helper ops `move`, `insert`, `remove`, `classes`, `tokens`, `pages`; `CheckpointStore` (git plumbing with a temporary index, refs under `refs/orion/checkpoints/`); Styles, Brand, Pages and Checkpoints panels.

**Part 4 (Waly):** Swift port of the Waly drawing layout; native circle hit-testing for board elements and live-frame elements; an `edit_element` Waly action that maps simple requests onto Part 3 operations; default switch flipped on.

### Errors (what the person sees)

| Situation | Behaviour |
|---|---|
| Board can't be read | Canvas shows "Couldn't open this Canvas." with **Try again**. Nothing is drawn, so nothing can be overwritten. |
| Save conflict (board changed elsewhere) | Banner: "This Canvas changed somewhere else." with **Reload**. Editing pauses until reload. Same rule as the web. |
| Save fails (network) | Retries 3 times (2 s, 5 s, 15 s). Then a banner: "Not saved yet." with **Retry save**. |
| Board over 4 MB | The edit that crossed the limit is undone, with the pill "This Canvas is full. Remove something first." |
| Live screen freezes | Same "This screen stopped responding" overlay with **Reload** as today. |
| Helper op refused (`not-literal`, `not-found`, `conflict`) | The panel says why in one line and offers **Describe to Orion**. |

### Testing

- Pure units: Swift Testing in `apps/mac/Tests/OrionAppCoreTests/Canvas/`. Run `cd apps/mac && swift test --filter OrionAppCoreTests`.
- Compatibility: a fixture `apps/mac/Tests/OrionAppCoreTests/Canvas/Fixtures/web-board.json` exported from a real web board must decode → encode → decode to an equal value, and keep every unknown key.
- Web handlers: vitest next to `native-stream-bridge.tsx`. Run `pnpm --filter @meld/web test -- native`.
- Helper ops: vitest in `packages/preview-edit`. Run `pnpm --filter @meld/preview-edit test`.
- App-level: Swift Testing in `apps/mac/Tests/OrionTests/` with `FakeFrameCommander`.
- CI runs on Linux and does **not** run Swift tests. Every Swift task must run `swift test` locally and paste the summary line in its report.
- Each part ends with a manual acceptance checklist in `docs/runbooks/orion-mac.md`.

### Risks

| Risk | Mitigation |
|---|---|
| A save from the Mac breaks something the web relies on | Raw-backed elements, the fixture round-trip test, and Part 1's last task opens a Mac-edited board in the web. |
| Rendering thousands of elements is slow | SwiftUI `Canvas` with culling to the visible rect. Part 1 has a 2000-element performance check (60 fps pan target on Apple silicon; must not drop below 30). |
| Weaker agents write sloppy Swift | Dispatch guide: strict rules, one task per agent, every task reviewed before merge. |
| The hidden web page isn't on the right room | Every bridge call carries `roomId` and the page refuses other rooms (existing pattern). |
