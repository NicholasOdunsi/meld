# Canvas without the hidden page: design

Date: 2026-12-15 · Mac app + small additions to the website's server · Approved by the owner ("alright") after the 15 Dec "Couldn't open this Canvas" report

---

## Read this part first (plain language)

**What's wrong today**

The Mac Canvas doesn't fetch anything itself. It asks a hidden copy of the website, running inside the app, to do it. That hidden copy:

- is sometimes still reloading, after the Mac wakes or after a website update. Canvas then says "Couldn't open this Canvas" (PR #86 papers over this with retries);
- can break the app when the website changes. That's what blanked prototype play on 14 Dec (#82);
- adds a step to everything: open the board, save the board, play a screen.

**What changes**

1. **Opening and saving the Canvas goes straight to Orion's server**, not through the hidden page. Canvas opens even while the hidden page is reloading, and the "Couldn't open this Canvas" message should be gone for good.
2. **Playing a screen reads it straight from the server too.** Play no longer waits for the hidden page.
3. **The tool that turns screen code into a usable page ships inside the Mac app.** A website update can't break play any more, and play works the moment the app opens.

**What you'll notice first:** open a project right after your Mac wakes up. Canvas is there straight away, with no error.

**Decisions I made for you** (none change what you'll see; tell me if any feel wrong):

- "Straight to the server" means the Mac calls Orion's own server directly, signed in as you, the same way the Shelf already does. It does not log in to the database separately. This keeps your data rules (who can see what) in one place.
- Each step ships on its own, in order. If anything new fails, the app quietly uses the old way through the hidden page, so nothing breaks while we switch.
- Part 3 of the play-speed plan (GitHub apps stay running) waits until this is done.

---

## Technical design (for implementers)

### What exists today (verified 2026-12-15 on main)

- `BoardStore.open` → `FrameModel.readBoard` → `commander.callString("window.__orionStream.readBoard…")` → `createBoardHandlers` (`apps/web/src/features/native/native-board-handlers.ts`) → server action `readRoomExcalidrawBoard` (`features/canvas-excalidraw/room-board-actions.ts`).
  - Save works the same way via `saveRoomExcalidrawBoard`.
  - `readBoard` returns `.failed` at once when `visibleStream`/`commander` isn't ready.
- **Server actions are a deploy-skew risk.** Their ids change every build, so a page loaded before a deploy can't call them after it.
- `GET /api/rooms/:roomId/live-screen/:screenId` and `GET …/live-flow` already show the route pattern. They create the Supabase server client from the request cookies, and RLS applies.
- **Mac auth.** The app's web views share the default `WKWebsiteDataStore`, which holds the signed-in Supabase cookies. ShelfCore uses its own device token, which is not usable here.

### Step 1: board read and save without the page

**Web**
- Add `GET /api/rooms/:roomId/board`. It returns the same JSON `readRoomExcalidrawBoard` returns today.
- Add `PUT /api/rooms/:roomId/board` with body `{ expectedRevision, document }`. It returns what `saveRoomExcalidrawBoard` returns.
- Both reuse the existing functions and `decodeBoard` / `MAX_SAVED_BYTES` checks. No copies.
- Validate the room id, return `Cache-Control: private, no-store`, and answer 401 when signed out.
- These are plain route handlers, so their URLs don't change between deploys.

**Mac**
- Add `BoardHTTPSource: BoardSource`. It calls those routes with `URLSession`, attaching the cookies for the site's host from `WKWebsiteDataStore.default().httpCookieStore`. It decodes with the existing `BoardReadResult.parse` / `BoardSaveResult.parse`.
- `NativeCanvas` gives `BoardStore` a source that tries HTTP first. It falls back to `FrameModel`'s page path on a network error or 404, so an older website still works.
- On 401, it reports `.failed`. The banner stays as it is, and PR #86's retries still apply.
- Waly drawing results (`walyDrawingResult`) stay on the page for now.

**Tests**
- Web: route tests for ok, wrong room, 401, oversize, and revision conflict. They use the real `decodeBoard` and the real JSON shapes. The Mac decoders parse a captured real reply.
- Mac:
  - `BoardHTTPSource` request shape, including cookies attached and correct URL/method/body;
  - fallback on 404 and on network error;
  - 401 → `.failed`;
  - a captured real reply decodes.

### Step 2: screen reads for play without the page

- The Mac reads `GET …/live-screen/:id` and `GET …/live-flow` itself, the same way as Step 1, with cookies.
- `toLiveRead` (legacy → html source with the preview theme) moves into a small function the bundled compiler page can run (see Step 3). Until Step 3, the page keeps compiling, and only the read moves.

### Step 3: the compiler ships inside the app

- Bundle the screen compiler worker, `runtime.js`, `assembleScreenDocument` and the live engine into a static page in the app bundle, built from the same packages at app build time.
- Load it in a hidden `WKWebView` from a local scheme (`orion-local://`), with no network.
- `LiveEngine` calls go to this page instead of the stream page. Saves still go to the server through a route (`PUT …/screens/:id/version`, replacing the `saveScreenVersion` server action).
- `RuntimeStore` is seeded from the bundled runtime, so the first play never downloads it.

### Order and checks

- Each step is its own PR, built by a GPT-6.3 Astra worker. Claude reviews every line, hand-tests on Pocket picnic, waits for all checks before merging, and merges only on the owner's word.
- Mac: `swift test --no-parallel`.
- Web: `tsc`, vitest, `pnpm run lint`, `pnpm build`.
- Every new reply shape gets a real-shape test.
