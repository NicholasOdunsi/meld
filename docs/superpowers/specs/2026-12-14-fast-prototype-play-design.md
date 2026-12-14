# Fast prototype play: design

Date: 2026-12-14 · Mac app + the website it talks to · Follows PR #81 (one read per screen, cached screens) and PR #82 (fix for the screen check)

---

## Read this part first (plain language)

**Where we are now** (measured on Pocket picnic, 14 Dec, after #82 went live)

- Pressing ▶ on a screen: **1–3 seconds** before it shows. Before #81 it was 4–7 seconds.
- Tapping Continue once a flow is playing: **instant**, because the next screens load in the background.
- Going back, or jumping to a screen that wasn't loaded ahead: 1–3 seconds again.
- Close the app and come back tomorrow: everything loads from scratch again.

**What changes for you**

1. **▶ shows the screen in well under a second, every time after the first.** Screens you've played before stay saved on your Mac. Opening them again doesn't go back to the server unless the screen has changed.
2. **A flow plays like one app, not a stack of pages.** When you press ▶ on a flow, all of its screens load together, at once. Tapping Continue, going back and jumping around never wait. What you type stays put: type a picnic name, go forward two screens, come back, and the name is still there.
3. **Big imported apps run for real.** For a project imported from GitHub, ▶ already runs the real app on your Mac. That app now stays running while the project is open, so the second ▶ doesn't start it again. Moving between pages uses the app's own links (no full reload).

**What you'll notice first:** press ▶ on "Plan a picnic", tap through to the end, press ‹ a few times. Nothing should wait.

**Decisions I made for you** (none change what you'll see; tell me if any feel wrong):

- Saved screens on your Mac are capped at about 200 MB. The oldest ones are dropped first.
- A flow that plays as one app loads at most 12 screens at once, the same limit flows already have. A single screen outside any flow plays the way it does today, just faster.
- If anything in the new way fails, play falls back to today's way, so a screen never stays blank.
- The work is done in three parts, in order. Each part ships on its own and is timed before the next one starts.

---

## Technical design (for implementers)

### What exists today (verified 2026-12-14 on main 322333f9)

- **Mac → page.** `LiveScreenSession.open` calls `FrameModel.liveOpen` (`LiveEngine.swift`), which runs `window.__orionStream.live.open(...)` in the hidden stream page. The reply is a JSON string that includes the whole compiled `document`.
- **Page.** `createLiveEngine` (`apps/web/src/features/native/native-live-engine.ts`):
  - `load` reads the screen once (GET `/api/rooms/:roomId/live-screen/:screenId`, from #81);
  - compiles it in the worker;
  - calls `assembleScreenDocument` (`packages/screen-runtime/src/document.ts`), which **inlines the ~1.2 MB runtime bundle plus the bridge and loader into every document**;
  - caches by version in memory (`byVersion`), but only for as long as the stream page lives.
- **Mac page.** Each screen is its own `WKWebView` (`LiveScreenView`), using `websiteDataStore = .nonPersistent()` and `loadHTMLString(document, baseURL: nil)`. `LiveScreenHost` keeps the page on screen until the next one paints, and opens up to 2 neighbours ahead. `prefetchFlow` warms the rest of the flow through `liveWarm`.
- **Measured costs per cold open:** read 1.3–1.6 s, compile and assemble ~0.5–1 s, moving the 1.2 MB string across the JS bridge plus parsing it in a fresh page 0.2–0.5 s, paint 0.1–0.4 s.
- **Page security rules.** `FRAME_CSP` (`frame-document.ts`) is `script-src 'unsafe-inline'` with `default-src 'none'`.
- **GitHub imports** already run the real dev server through a Build Star (`WalyDevelopment`, `frame.showBuildInCanvas`, `StarPreviewLayer`). `FrameModel` can move the preview with `window.__orionFrame.navigate(path)`.

### Part 1: The runtime loads once, and screens stay saved on the Mac

Goal: a warm open never crosses the network, and a cold open moves kilobytes instead of 1.2 MB.

**Web**
- `assembleScreenDocument` gets an optional `runtimeSrc?: string`.
  - When it's set, the bootstrap becomes `<script src="${runtimeSrc}"></script>` and does not inline the bundle.
  - The bridge and loader stay inline. They're small and tied to the document.
  - When it's not set, nothing changes. The web Canvas keeps inlining.
- New stream handler `live.runtime()` returns `{ status: "ok", hash, js }`. `hash` is the sha256 of the bundle, computed once per page load.
- `live.open` accepts `runtime: "external"`. The engine then assembles with `runtimeSrc: "orion-runtime://bundle/<hash>.js"` and adds `orion-runtime:` to `script-src` in that document's CSP only. Every other field of `open` is unchanged.
- Cache key: `byVersion` stays keyed by version id. An external-runtime document is cached under `"<versionId>|ext"`, so the two forms never mix.

**Mac**
- `RuntimeStore` (new, OrionAppCore):
  - stores `<hash>.js` under `Application Support/Orion/Runtime/`;
  - asks the page for `live.runtime()` when the file is missing;
  - keeps only the newest 2 hashes.
- `RuntimeSchemeHandler: WKURLSchemeHandler` serves `orion-runtime://bundle/<hash>.js` from `RuntimeStore` with `Content-Type: text/javascript`. Unknown hash: fail the task, and the page's error path triggers the fallback below.
- `LiveScreenView` registers the handler on its configuration.
- `ScreenDocumentStore` (new, OrionAppCore):
  - a disk cache under `Caches/Orion/Screens/` keyed by `versionID`, holding the external-runtime document plus `kind`, `files`, `entry` and `editable`;
  - LRU at 200 MB;
  - entries are immutable because versions are immutable;
  - a saved edit writes a new version id, so it never needs invalidating.
- `LiveScreenSession.performOpen`:
  1. If `versionID` is known and `ScreenDocumentStore` has it, show that document at once.
  2. Still call `live.open` in the background to get an engine session, which tweaks and editing need. Tell the page not to send the document back with `documentless: true`, a new `open` flag that replies without `document` when the version matches.
  3. Otherwise open as today with `runtime: "external"` and save the result.
- Fallback: if the external-runtime document fails to paint within 3 s, or the page reports a script error before `ready`, reopen once without `runtime: "external"`. Mark that hash bad for this run.
- Old site compatibility: the open schema is `.strict()`. If `live.runtime` is missing or open rejects the new fields, use today's path. This follows #81's retry pattern.

**Tests**
- Web unit tests:
  - `assembleScreenDocument` with and without `runtimeSrc`;
  - CSP contains `orion-runtime:` only in the external form;
  - `live.runtime` hash stability;
  - `documentless` reply.
- Mac unit tests:
  - `ScreenDocumentStore` LRU and round trip;
  - `RuntimeStore` keeps 2;
  - scheme handler serves the right bytes and fails unknown hashes;
  - `performOpen` uses the cache and still opens a session.
- Real-shape test: parse a captured real `open` reply. Not mocked, because #82's bug hid behind mocks.

### Part 2: A flow plays as one running app

Goal: every move inside a flow is instant and keeps what was typed.

**Web**
- New GET `/api/rooms/:roomId/live-flow?screens=<id,id,…>` (≤12 ids). It returns `{ records: LiveScreenRecord[] }` from one batched query: screens, current versions and layouts with `in (...)`. It reuses `readLiveScreen`'s parts, not a copy.
- New stream handler `live.openFlow({ roomId, screens: [{ boardScreenId, versionId? }], runtime: "external" })`:
  - reads missing screens in one call;
  - compiles them through the existing queue at "now" priority;
  - returns `{ status: "ok", host: string, screens: [{ boardScreenId, versionId, session, document }] }`;
  - `host` is a small flow document that holds each screen in its own same-origin `<iframe srcdoc>`, and only the current one is visible;
  - per-screen documents are the same ones Part 1 caches.
- The flow host listens for each iframe's `goto` / `data-meld-action` message. It switches visibility itself when the target is in the flow, which takes zero round trips, and posts `{ type: "flow-moved", boardScreenId }` to the Mac. A target outside the flow is posted as today's `goto`, and the Mac handles it the normal way.

**Mac**
- When `LiveScreenHost` plays an element that belongs to a flow (`flows` is already supplied), it opens the flow once with `openFlow`. It loads `host` into the element's single `WKWebView`. Screens already in `ScreenDocumentStore` are passed in by version so the page skips them.
- `flow-moved` updates the route, ‹ history and the play pill without loading anything.
- ‹ sends `{ type: "flow-back" }` to the host page, which switches visibility.
- Tweak / Edit on a flow screen uses that screen's engine session. Selection and inspect messages are forwarded from the visible iframe only.
- A single screen outside any flow keeps today's path, with Part 1 caching.
- Memory guard: a flow host keeps at most 12 iframes. Hidden iframes are not unloaded, which is the point (state stays). Stopping play drops the whole host.

**Tests**
- Web unit tests:
  - batched route returns records in request order, with absent records;
  - `openFlow` reuses cached versions;
  - host document switches on `goto` and posts `flow-moved`;
  - out-of-flow target posts `goto`.
- Mac unit tests: route and ‹ history driven by `flow-moved`; stop drops the host; out-of-flow tap uses the old path.
- Hand test on Pocket picnic: type a name, go forward 2 screens, come back, and the name is kept. Time every move.

### Part 3: Big imported apps keep running

Goal: the real dev server is started once per project session and stays warm.

- The Build Star that serves a GitHub project's dev server stays up while that project's tab is open, instead of being stopped when play stops. It stops when the tab closes or after 20 minutes idle.
- ▶ on a GitHub flow card reuses the running server. It calls `__orionFrame.navigate(path)` (client-side route change) instead of loading a new URL.
- Flow-card pictures for GitHub pages are saved with `ScreenDocumentStore`'s sibling picture cache, so See full flow shows pictures instantly on reopen.
- This part only adjusts how long the existing dev-server path lives and how it moves between pages. It does not add a new way to run apps.

### Order, workers, checks

- **Part 1 first.** Re-time on Pocket picnic: cold ▶, warm ▶, and ▶ after an app restart. Expected: warm under 300 ms, cold under 1.5 s.
- **Part 2 next,** on top of Part 1.
- **Part 3 last.** It's independent of Parts 1–2, so it can start once Part 1 is merged.
- Each part is built by a Grok worker in its own workspace. Claude reviews every line, hand-tests on the live preview build, then opens the PR.
- Rules for every part:
  - no force unwraps, `try!`, `fatalError`, `print` or `AnyView`;
  - OrionDesignSystem tokens;
  - `swift test --no-parallel`;
  - web `tsc`, vitest, `pnpm build`;
  - every new reply shape gets a real-shape test.
