# Native Canvas Part 3: Onlook-style visual editing, implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. Read `docs/superpowers/plans/2026-12-09-native-canvas-dispatch-guide.md` sections 3–4 first.

**Goal:** While editing a Build Star's running app on the native board, the owner can see the page as **Layers**, drag elements to new places, **Add** and **Remove** elements, edit **Tailwind classes**, change the app's **Brand** colours and fonts, jump between **Pages**, and go back to any **Checkpoint**.

**Architecture:** Every code change goes through the bundled `edit-helper.mjs` (`packages/preview-edit`), which already reads and rewrites a build's files safely (inside the worktree only, `.tsx/.jsx/.js` only, size-limited). This part adds helper operations: `remove`, `move`, `insert`, `classes`, `setClasses`, `tokens`, `setToken`, `pages`. Each one that writes returns the same `changes: [{path, before, after}]` the existing `apply` returns, so the existing `PreviewEditHistory` undo and `restore` keep working. The page overlay (`overlay.ts`) gains a DOM `tree()` for Layers. Checkpoints are Git snapshots stored under `refs/orion/checkpoints/<starId>` using a temporary index, so the branch, index and HEAD are never touched. All panels are SwiftUI tabs in the Part 2 `PreviewEditPanel`.

**Tech Stack:** TypeScript (Babel standalone AST, already a dependency), vitest; Swift 6.2, SwiftUI, Swift Testing; git CLI.

**Depends on:** Part 2 merged. **Orchestrator refresh step:** re-check `PreviewEditPanel.swift`, `PreviewEditor.swift`, `packages/preview-edit/src/cli.ts` and `overlay.ts` against this plan before dispatching.

## Global Constraints

- Helper requests stay zod-validated with `.strict()` objects. Every op answers `{ ok: true, … } | { ok: false, reason }`, with `reason` ∈ `"not-found" | "not-literal" | "too-large" | "outside-root" | "conflict" | "other-file" | "no-tailwind" | "no-tokens"`.
- Writes only inside the build worktree, never into `node_modules`, only files the existing `resolveInRoot` accepts (plus `.css` for `setToken`, see 3.3).
- After any helper build, `pnpm --filter @meld/preview-edit build` must be run and the regenerated `apps/mac/Sources/Orion/Resources/PreviewEdit/*` committed (CI checks this).
- Edits are refused while the build is running or waiting on approval (existing `lockReason`).
- Every write is undoable through `PreviewEditHistory` (record `changes`).
- Checkpoints: ref namespace `refs/orion/checkpoints/<starId lowercased>`; the History tab lists the newest 100. Each checkpoint's parent is the one before it, so older ones stay reachable through the chain. That's accepted: git stores each file version once, so the chain only grows by what actually changed. Never run `git checkout`, `reset`, `stash`, or `commit` on the user's branch.
- Panel copy exactly as written.

## File map

```
packages/preview-edit/src/
  overlay.ts                 3.1  + tree(), selectPath(), highlightPath()
  structure.ts (+test)       3.2  remove, move, insert
  snippets.ts (+test)        3.2  what Add inserts
  project-styles.ts (+test)  3.3  classes, setClasses, tokens, setToken
  pages.ts (+test)           3.3  pages
  cli.ts                     3.2, 3.3  request union grows
apps/mac/Sources/OrionAppCore/Canvas/
  LayerTree.swift            3.1  nodes → rows
  CheckpointPlan.swift       3.4  pure: git argument lists, parsing
apps/mac/Sources/Orion/Canvas/Edit/
  CheckpointStore.swift      3.4  runs git
  LayersTab.swift            3.5
  AddMenu.swift              3.5
  StylesTab.swift            3.6
  BrandTab.swift             3.6
  PagesTab.swift             3.6
  HistoryTab.swift           3.7
apps/mac/Sources/Orion/Project/PreviewEditor.swift   3.5–3.7  new requests
```

---

### Task 3.1: Page tree for Layers

**Files:**
- Modify: `packages/preview-edit/src/overlay.ts`, `overlay-core.ts`
- Test: `packages/preview-edit/src/overlay-core.test.ts` (extend)
- Create: `apps/mac/Sources/OrionAppCore/Canvas/LayerTree.swift`
- Modify: `apps/mac/Sources/Orion/Project/PreviewEditor.swift` (`PreviewMessage` gains nothing: the tree is pulled, not pushed)
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/LayerTreeTests.swift`

**Interfaces:**
- Produces (TS, in `overlay-core.ts`, pure and jsdom-testable): `export type TreeNode = { path: number[]; depth: number; tag: string; label: string; children: number }` and `export function pageTree(root: Element, win: Window, limit = 800): TreeNode[]`, a depth-first walk over `isPickable` elements (skip `script, style, link, meta, noscript, template`, and Orion's own `orion-*` nodes), depth ≤ 14. `label` is the first of: `aria-label`, the element's own trimmed text up to 40 chars, `#id`, the first class name, or empty. `children` is the pickable child count.
- Produces (TS, on `window.__orionPreviewEdit` in `overlay.ts`): `tree(): TreeNode[]`, `selectPath(path: number[]): boolean` (calls the existing `pick` on `elementAt(document.body, path)`), `highlightPath(path: number[] | null): void` (hover outline only).
- Produces (Swift): `public struct LayerNode: Decodable, Equatable, Sendable { path: [Int]; depth: Int; tag: String; label: String; children: Int }`, `public enum LayerTree { static func decode(_ json: Any?) -> [LayerNode]; static func visible(_ nodes: [LayerNode], collapsed: Set<[Int]>) -> [LayerNode] }` (hides the descendants of collapsed paths).

- [ ] **Step 1: Failing tests.** TS: a jsdom page `<main><h1>Hi</h1><section aria-label="Plans"><div class="card">A</div><script></script></section></main>` → 4 nodes, labels `["", "Hi", "Plans", "A"]`, paths `[[0],[0,0],[0,1],[0,1,0]]`, `children` of main = 2; limit respected. Swift: decode from a Foundation array; `visible` with `[[0,1]]` collapsed drops `[0,1,0]`.
- [ ] **Step 2: Run** `pnpm --filter @meld/preview-edit test` and `swift test --filter LayerTreeTests` → fail.
- [ ] **Step 3: Implement**, then `pnpm --filter @meld/preview-edit build`.
- [ ] **Step 4: Verify** both test suites and the build; commit the regenerated `overlay.js`.
- [ ] **Step 5: Commit** — `git commit -m "Preview edit: page tree for Layers"`.

---

### Task 3.2: Remove, move and add elements in the code

**Files:**
- Create: `packages/preview-edit/src/structure.ts`, `structure.test.ts`, `snippets.ts`, `snippets.test.ts`
- Modify: `packages/preview-edit/src/cli.ts` (three new ops)
- Modify: `packages/preview-edit/src/edit-session.ts` (export `resolveInRoot`, which is module-private today, so the new cli wrappers reuse its checks instead of copying them)

**Read first:** `edit-session.ts` (how `apply` finds a file with `resolveInRoot`, reads it, checks size, locates the element with `locateElementAt`, writes, and builds `changes`), `locate-element.ts`.

**Interfaces:**
- Produces (cli request shapes, add to the `Request` union):

```ts
z.object({ op: z.literal("remove"), root: z.string().min(1), src: Source }).strict(),
z.object({ op: z.literal("move"), root: z.string().min(1), src: Source,
  target: Source, position: z.enum(["before", "after", "inside-start", "inside-end"]) }).strict(),
z.object({ op: z.literal("insert"), root: z.string().min(1), src: Source,
  snippet: z.enum(["text", "box", "image", "button"]), position: z.enum(["after", "inside-end"]) }).strict(),
```

- Each answers `{ ok: true, changes: Change[] } | { ok: false, reason }`.
- `structure.ts` exports `removeElement(source: string, range: ElementRange): string | Failure`, `moveElement(source: string, from: ElementRange, to: ElementRange, position): string | Failure`, `insertElement(source: string, at: ElementRange, snippet: string, position): string | Failure`. These are pure string → string functions that use Babel to check the element's parent, so they test without a filesystem. The cli wrappers do the file work the way `apply` does.

Rules:
- An element can be removed or moved only when its parent in the AST is a `JSXElement` or `JSXFragment` (a literal place in the markup). Inside `{cond && …}`, `.map(…)` or a returned expression → `"not-literal"`.
- `move` only within one file (different files → `"other-file"`). `inside-*` needs the target to be a non-self-closing element. Moving an element into itself or its own descendant → `"not-literal"`.
- Text moves keep the source's own indentation for the first line and re-indent the rest to the target's indentation (count leading spaces of the target's line).
- Removing the only child of an element leaves the parent's tags on their own lines (no `<div></div>` collapse is needed).
- `snippets.ts`: `export function snippet(kind, tailwind: boolean): string`. With Tailwind (the project's `package.json` lists `tailwindcss` in any dependency field):
  - text: `<p className="text-base">New text</p>`
  - box: `<div className="min-h-16 rounded-lg border border-dashed p-4" />`
  - image: `<img src="https://placehold.co/600x400" alt="" className="w-full rounded-lg" />`
  - button: `<button type="button" className="rounded-lg bg-black px-4 py-2 text-white">Button</button>`
  
  Without Tailwind, the same with `style={{…}}` objects of equivalent values.

- [ ] **Step 1: Failing tests** (`structure.test.ts`) with inline TSX sources: remove a middle `<li>`; refuse remove inside `items.map(...)`; move `<h2>` after `<p>` (same parent) and into a `<section>` (`inside-end`) with re-indentation checked by exact string; refuse moving a parent into its child; insert each snippet after an element and inside-end; the result always parses with Babel (`@babel/standalone` `transform` with `presets: ["typescript", "react"]`, `filename: "x.tsx"`). Snippet tests: Tailwind vs not.
- [ ] **Step 2: Run** → fail. **Step 3: Implement.** **Step 4:** cli tests for each op through `handle()` against a temp dir (copy the pattern in `cli.test.ts`), including `outside-root` and `too-large`.
- [ ] **Step 5: Build** `pnpm --filter @meld/preview-edit build`; run all package tests.
- [ ] **Step 6: Commit** — `git commit -m "Preview edit: remove, move and add elements"`.

---

### Task 3.3: Classes, brand tokens and pages

**Files:**
- Create: `packages/preview-edit/src/project-styles.ts` (+ test), `pages.ts` (+ test)
- Modify: `packages/preview-edit/src/cli.ts`, `packages/preview-edit/package.json` (add `postcss`)

**Interfaces (cli ops):**

```ts
z.object({ op: z.literal("classes"), root, src: Source }).strict(),
//  → { ok: true, classes: string[] } | { ok: false, reason: "not-literal" | ... }
z.object({ op: z.literal("setClasses"), root, src: Source, classes: z.array(z.string().regex(/^[^\s"'`{}<>]{1,80}$/)).max(60) }).strict(),
//  → { ok: true, changes }
z.object({ op: z.literal("tokens"), root }).strict(),
//  → { ok: true, tokens: { name: string; value: string; kind: "colour" | "font" | "other"; file: string }[] } | { ok: false, reason: "no-tokens" }
z.object({ op: z.literal("setToken"), root, name: z.string().regex(/^--[a-zA-Z0-9-_]{1,60}$/), value: z.string().max(200).refine(v => !/[;{}]/.test(v)) }).strict(),
//  → { ok: true, changes }
z.object({ op: z.literal("pages"), root }).strict(),
//  → { ok: true, pages: { route: string; file: string }[] }
```

Rules:
- `classes` reads `className="…"` (string literal) or ``className={`…`}`` without `${}`. Anything else (`cn(...)`, variables) → `"not-literal"`. `setClasses` writes `className="a b c"` back in the same literal form and keeps the order the owner gave.
- `tokens` looks, in this order, at `app/globals.css`, `src/app/globals.css`, `src/index.css`, `src/styles/globals.css`, `styles/globals.css`. It reads custom properties declared directly inside `:root { … }`, `.dark { … }` (reported with name suffix ` (dark)`) and Tailwind v4 `@theme { … }` / `@theme inline { … }`. `kind`: `colour` when the value parses as a hex, `rgb(a)`, `hsl(a)`, `oklch`, or the name contains `color`/`colour`/`background`/`foreground`/`primary`/`accent`; `font` when the name contains `font`; else `other`. Use `postcss` (add `"postcss": "8.5.23"` to the package's dependencies; it's already the version `screen-runtime` uses).
- `setToken` rewrites the first declaration of that name (in the order above) and returns `changes`. `.css` files are allowed for this op only, through a `resolveCssInRoot` that copies `resolveInRoot`'s checks with `\.css$`.
- `pages`: Next.js App Router (`app/` or `src/app/`): every `page.(tsx|jsx|ts|js)`; route = folders joined, skipping `(group)` folders and `@slot` folders, `[id]` → `:id`, `[...all]` → `*`. Pages Router (`pages/` or `src/pages/`): every file except `_app`, `_document`, `_error`, `api/**`; `index` → `/`. Otherwise one page `{ route: "/", file: <entry> }` from `index.html` or `src/main.tsx`. Sorted by route; max 200.

- [ ] Steps: failing tests for each rule (literal vs `cn()`; round-trip classes; tokens from `:root`, `.dark`, `@theme inline`; `setToken` changes only that line; App Router with groups, dynamic and catch-all; Pages Router; Vite fallback) → implement → cli tests → build → commit `"Preview edit: classes, brand tokens and pages"`.

---

### Task 3.4: Checkpoints

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Canvas/CheckpointPlan.swift`
- Create: `apps/mac/Sources/Orion/Canvas/Edit/CheckpointStore.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/Canvas/CheckpointPlanTests.swift`, `apps/mac/Tests/OrionTests/Canvas/CheckpointStoreTests.swift`

**Interfaces:**
- Produces (pure):

```swift
public struct Checkpoint: Equatable, Sendable { public let id: String; public let date: Date; public let label: String }

public enum CheckpointPlan {
    public static func ref(for starID: String) -> String            // "refs/orion/checkpoints/<lowercased>"
    public static let limit = 100
    /// Commands (argument lists for `git -C <worktree>`), run in order with GIT_INDEX_FILE=<temp index> for the first three.
    public static func snapshot(label: String, parent: String?) -> [[String]]
    //  [["read-tree", "HEAD"], ["add", "-A"], ["write-tree"], ["commit-tree", "<TREE>", "-p", parent, "-m", label] (no -p when parent is nil)]
    public static func parseLog(_ output: String) -> [Checkpoint]  // lines "<sha>\t<unix seconds>\t<label>"
    public static func logArguments(ref: String) -> [String]       // ["log", "--format=%H%x09%ct%x09%s", "-n", "100", ref]
    public static func addedFiles(_ nameStatus: String) -> [String] // paths with status "A" from `git diff --name-status`
}
```

- Produces (`CheckpointStore`, `@MainActor @Observable final class`): `init(git: any GitRunning = SystemGit())`, `func list(starID:worktree:) async -> [Checkpoint]`, `func save(_ label: String, starID:worktree:) async -> Checkpoint?`, `func restore(_ checkpoint: Checkpoint, starID:worktree:) async -> Bool`, and `protocol GitRunning: Sendable { func run(_ arguments: [String], in directory: URL, environment: [String: String]) async -> (status: Int32, output: String) }`. `SystemGit` runs `/usr/bin/git` with a 20 s timeout, in the same style as `PreviewEditHelper`.

Rules:
- `commit-tree` needs an author and committer, and fails ("Please tell me who you are") on a Mac or test machine with no git identity configured. Always pass `GIT_AUTHOR_NAME=Orion`, `GIT_AUTHOR_EMAIL=orion@localhost`, `GIT_COMMITTER_NAME=Orion`, `GIT_COMMITTER_EMAIL=orion@localhost` in its environment. These commits never land on the user's branch.
- `save`: temp index at `FileManager.default.temporaryDirectory/orion-checkpoint-<uuid>.index`, deleted afterwards. Reads the current ref (`git rev-parse --verify -q <ref>`) as the parent, runs `snapshot`, substitutes `<TREE>` with the `write-tree` output, then `git update-ref <ref> <commit>`. If the new tree equals the parent's tree (`git rev-parse <parent>^{tree}`), it doesn't make a new checkpoint and returns the parent.
- `restore`: first `save("Before going back", …)` (so restoring is undoable; if nothing changed since the newest checkpoint, `save` returns that one, which already holds the current state, and no "Before going back" row is added), then deletes the files added since the target (`git diff --name-status <target> <justSaved>` → `addedFiles`), then `git restore --source=<target> --worktree -- .`. Never touches HEAD or the index.
- On a worktree with no commits (`read-tree HEAD` fails), use `["read-tree", "--empty"]` instead.

- [ ] **Step 1: Failing pure tests** for every `CheckpointPlan` function.
- [ ] **Step 2: Failing integration test** in `CheckpointStoreTests` using a real temp git repo (`git init`, commit one file, `SystemGit()`): save → edit file + add a new file → save → edit the file again (not saved) → restore the first → the edit is undone, the new file is gone, `git status --porcelain` shows only the original state, `git log` on the branch still has one commit, and `list` now has three checkpoints (the newest is "Before going back"). Add a second case: restoring right after a save (no unsaved change) adds no checkpoint. Run git in the test with `HOME` pointed at an empty temp dir, so a missing global identity is covered.
- [ ] **Step 3: Implement.** **Step 4: Run** both. **Step 5: Commit** — `git commit -m "Native Canvas: checkpoints for build worktrees"`.

---

### Task 3.5: Layers tab, drag to move, Add and Remove

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/Edit/LayersTab.swift`, `AddMenu.swift`
- Modify: `apps/mac/Sources/Orion/Canvas/Live/PreviewEditPanel.swift` (tab bar: **Edit · Layers · Styles · Brand · Pages · History**, icon + tooltip each; this task adds Layers and keeps Edit)
- Modify: `apps/mac/Sources/Orion/Project/PreviewEditor.swift` (new requests below)
- Modify: `apps/mac/Sources/Orion/Project/CanvasLivePreview.swift` (expose `tree()`, `selectPath`, `highlightPath` calls through its coordinator)
- Test: `apps/mac/Tests/OrionTests/PreviewEditorTests.swift` (extend), `apps/mac/Tests/OrionTests/Canvas/LayersTabTests.swift`

**Interfaces:**
- `PreviewRequest` gains `.remove`, `.move(target: PreviewSource, position: String)`, `.insert(snippet: String, position: String)`. `PreviewEditor.handle` sends the matching helper op for the current `source`, records `changes` in `PreviewEditHistory`, then asks the page to `reselect()`.
- `PreviewEditor` gains `func source(forPath path: [Int]) async -> PreviewSource?`: it selects the path in the page, waits for the `picked` message (max 1.5 s, the web's `RESELECT_WAIT_MS`), and returns its `src`. Drag-to-move uses it to turn the drop target row into a `Source`.

Behaviour and copy:
- **Layers** lists `LayerTree.visible` rows: indent 12 pt per depth, a disclosure triangle when `children > 0`, `tag` in secondary colour then `label`. Hover a row → `highlightPath`. Click → `selectPath` (the Edit tab then shows that element). The selected element's row is highlighted.
- Refresh the tree when the tab opens, after every write, and on the page's `picked`/`cleared` messages (debounced 300 ms).
- Drag a row onto another row: the top third means **before**, the middle means **inside-end** (only when the target can have children), the bottom third means **after**. A 2 pt `OrionColorRole.focus` line or box shows where it will go. Drop sends `.move`. A refused move shows the reason in one line: `not-literal` → **"That part is built by code, so it can't be moved here."**, `other-file` → **"It lives in another file, so it can't move there yet."**
- **Add** button (plus icon) in the Layers header and the Edit tab header: a menu **Text · Box · Image · Button**, inserted **after** the selected element (or **inside** when ⌥ is held: "Add inside").
- **Remove** button (trash icon) in both headers and the ⌫ key while the panel has focus: sends `.remove`. Undo restores it.

- [ ] Steps: failing `PreviewEditorTests` with the existing fake helper (each request sends the right JSON op; refused reasons map to the copy above; undo after remove calls `restore`) → failing `LayersTabTests` for the drop-position maths (y in row → before/inside/after) → implement → by eye: reorder two cards in a real Build Star and add a button → screenshots → commit `"Native Canvas: Layers, drag to move, add and remove"`.

---

### Task 3.6: Styles, Brand and Pages tabs

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/Edit/StylesTab.swift`, `BrandTab.swift`, `PagesTab.swift`
- Modify: `PreviewEditPanel.swift`, `PreviewEditor.swift` (requests `.classes`, `.setClasses([String])`, `.tokens`, `.setToken(name:value:)`, `.pages`)
- Modify: `CanvasLivePreview.swift` (navigate to a route: load `baseURL + route`, replacing `:param` segments using the prompt below)
- Test: `apps/mac/Tests/OrionTests/PreviewEditorTests.swift` (extend), `apps/mac/Tests/OrionTests/Canvas/StylesTabTests.swift`

Behaviour and copy:
- **Styles**: the selected element's classes as removable chips (× on each), plus a field **"Add a class"** (Return adds; spaces split into several). Changes are sent as one `.setClasses` 400 ms after the last change. `not-literal` → **"These classes are worked out by code (for example with cn()), so edit them in Code or describe the change."** Without Tailwind, the tab says **"This app doesn't use Tailwind."**
- **Brand**: two groups, **Colours** (swatch + name + value; click opens a `ColorPicker`; on close it sends `.setToken` with `#rrggbb`) and **Fonts** (name + value text field; Return sends). **Other** tokens are listed read-only under a disclosure **"Other values"**. With no tokens: **"No brand colours found. Orion looks in globals.css or index.css."**
- **Pages**: a list of routes (monospace) with their file in secondary text. Click → the preview navigates there. A route with `:param` asks for a value in a small popover **"Value for :param"** before navigating.

- [ ] Steps: failing tests (request JSON for each op; chip add/remove debounced into one `setClasses`; route param substitution) → implement → screenshots of each tab on a real Next.js build → commit `"Native Canvas: Styles, Brand and Pages tabs"`.

---

### Task 3.7: History tab and automatic checkpoints

**Files:**
- Create: `apps/mac/Sources/Orion/Canvas/Edit/HistoryTab.swift`
- Modify: `PreviewEditPanel.swift`, `PreviewEditor.swift` (init gains `beforeWrite: @MainActor (String) async -> Void`), the place `FrameModel` starts a build (find `build: true` in `apps/mac/Sources/Orion/Frame/FrameModel.swift` and the composer send path), and `NativeCanvas.swift` (one `CheckpointStore` for the app)
- Test: `apps/mac/Tests/OrionTests/Canvas/AutoCheckpointTests.swift`

Behaviour and copy:
- Automatic checkpoints:
  - **"Before your edit"**: before the first helper write after 30 s with no writes (so a burst of tweaks is one checkpoint).
  - **"Before Orion's build"**: before a build request for that Star is sent.
- **History** tab: newest first, each row shows the label and a relative time ("2 min ago"). Hover shows **Go back**. Clicking it asks in an `OrionDialog`: title **"Go back to this checkpoint?"**, body **"Your app's files return to how they were at <time>. Orion saves where you are now first, so you can come back."**, buttons **Cancel** / **Go back**. After restoring: the pill **"Went back. Your previous state is saved as a checkpoint."**, the preview reloads, and the edit history (`PreviewEditHistory`) for that Star is cleared, because its line-level undo no longer matches the files.
- Restoring is refused while the build is running (existing `lockReason`).

- [ ] Steps: failing tests with a fake `GitRunning` (a burst of three writes → one save; a build send → one save labelled "Before Orion's build"; restore clears edit history) → implement → by eye: edit, build, go back, come forward → screenshots → commit `"Native Canvas: History tab and automatic checkpoints"`.

---

### Task 3.8: Part 3 acceptance

- [ ] Add to `docs/runbooks/orion-mac.md`:

```markdown
## Native Canvas, Part 3 (visual editing)

On a Next.js + Tailwind Build Star with its preview running and Edit preview on:

1. Layers lists the page; hovering a row outlines the element; clicking selects it.
2. Drag a card above its sibling: the page and the file both change; Undo puts it back.
3. Drag an element out of a .map() list: the "built by code" message shows and nothing changes.
4. Add a Button after a heading; Remove it; Undo brings it back.
5. Styles: remove a class and add one; the page updates once per pause.
6. Brand: change the primary colour; every place using it changes.
7. Pages: every page is listed; clicking one navigates the preview.
8. History: an edit and a build each left a checkpoint; Go back restores the files and keeps a "Before going back" checkpoint; going back to that restores the newer state.
9. `git status` and `git log` in the build's worktree show no commits or staged files from Orion.
```

- [ ] Walk it with the owner; open the Part 3 PR. Commit `"Runbook: Native Canvas Part 3 checks"`.
