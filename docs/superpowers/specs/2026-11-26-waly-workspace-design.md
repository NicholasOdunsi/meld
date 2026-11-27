# Waly workspace: talk, point and drop instead of chat (design)

Date: 2026-11-26 · Status: Part 1 shipped; Part 2 (voice) built 2026-11-27 · Mac app only (the web app stays as it is)
Mockups: `.context/artifacts/waly-workspace` (first flow), `.context/artifacts/waly-states`
(empty state, panes, Waly's states, text styles) and `.context/artifacts/waly-brand` (the same,
with your icons, Segoe UI/Selawik and the pixel Phosphor icons).

## Read this part first (plain language)

A project in the Mac app currently opens as a chat stream with a side panel. This spec
replaces that with a **workspace**: a calm, empty surface with a toolbox at the bottom,
plus **Waly**, the pixel star-wand who listens to you and does the work.

**What you'll do:**

1. **Open a project and see the empty workspace.** The project fills the Orion window
   with the sidebar hidden. Home, the selected project tab and New Project sit
   beside the traffic lights. The project tab has a close button.
   The pixel-lettered keyboard rests quietly, with ⌥ in Orion blue. Clicking ⌥ does not
   show a wand; that arrives with the real summon. D, C and O open Docs, Canvas and Browser.
2. **Open tools.** Press D, C or O, click their keycaps, or use the floating palette.
   Up to **three tools** can be on screen at once:
   - 1 tool fills the space.
   - 2 tools sit side by side.
   - 3 tools: one big on the left, two stacked on the right.

   The letter keys only work when **you haven't clicked into a tool**. While you're
   typing in a Doc or working on the Canvas, every key goes to that tool. If the tool is
   already open, its pane just flashes. Click empty space or press esc to "let go"
   of a pane.
   The tool strip is open by default, floating above the panes. Its X collapses it
   into the Orion logo, and clicking the logo opens it again.

3. **Drop anything.** Drag in a file, a web link or a GitHub link, or paste one with ⌘V.
   It opens in the right tool: a file in Docs, a web page in Browser, a GitHub repo in
   Browser. The whole surface lights up while you drag, so there's nothing small to
   aim at. Summon Waly to see the question **"What do you want me to do with it?"**
4. **Summon Waly by tapping ⌥ (Option).** In the current workspace, the wand appears briefly. In the planned voice experience, your arrow turns into the wand, so **Waly is
   your cursor**. Talk normally and your words appear right beside the wand as you
   speak. While it's listening you can **drag to circle things** ("make *this* bigger").
   **Tap ⌥ again to send.** Press esc to cancel. Nothing is typed anywhere.
5. **Waly does it.** Your normal arrow comes back. Waly flies to the spot it's working on
   and sways (the same "working" signal as the hats). It opens the right tool itself
   when needed, for example the Canvas to design a page or the Browser to show a running
   app.
6. **Waly answers in text, two ways:**
   - **A question or a suggestion** appears in a **pixel speech bubble** that types
     itself out. There are **no buttons in it. You answer by talking**: tap ⌥ and say
     "yes", "do the second one" or anything else.
   - **A quick note** like "Done" appears in a **small caption pill** beside the wand,
     which fades after a few seconds.
   - Speaking out loud is an **optional setting** (off by default). It uses the Mac's
     own built-in voice.

**Waly's nine states** (each shown animated in the mockup):

| State | When | What you see |
|---|---|---|
| Resting | Nothing happening | Wand is hidden |
| Summoned | You tapped ⌥ | Your arrow pops into the wand with a sparkle |
| Listening | Until you tap ⌥ again | Star glows with your voice; your words trail beside it |
| Pointing | You drag while listening | Orion blue trail circles what "this" means |
| Thinking | You tapped ⌥ to send | Star spins for a beat |
| Working | The AI is doing it | Wand sways at the spot; Orion blue shimmer on what's changing; normal arrow back |
| Needs you | Waly asked a question | Wand hops (same as the hats); bubble shows the question |
| Didn't catch that | Too quiet or unclear | Wand shakes and dims: "Didn't catch that. Tap ⌥ and try again" |
| Done | Finished | Small star burst, "Done" pill, back to resting |

**What you need to pay for: nothing new.**
- **Hearing** uses Apple's speech recognition, which is built into macOS and runs on
  your Mac. It's free, private and works offline.
- **Thinking and doing** uses the same AI and build engine Orion already uses
  (DeepSeek, Claude or Codex, as today).
- **Seeing what you circled** uses a picture of that spot plus the Canvas "point at it"
  editing you already have.

**The first time you summon Waly**, macOS asks two questions: "Allow microphone?" and
"Allow speech recognition?". If you say no, Waly says so in its bubble and points you to
System Settings. Everything else in the workspace still works.

**What it will not do (version 1):**
- No web version. The web app keeps today's chat.
- No "always listening" or wake word. Waly only hears you between your two ⌥ taps.
- Waly doesn't talk out loud unless you turn the setting on.
- Each of the three enabled tools opens at most once.
- Docs is a simple writing pad plus a viewer for dropped files (PDF, images, Word and
  so on). Not a full word processor.
- Terminal is disabled in the workspace. Its native implementation remains in the app.
- Window chrome (the sidebar versus the tab bar in your screenshot) is **not** part of
  this spec. It's the next step of the front-end review.

### Decisions I made for you (say if any are wrong)

1. **The old chat stream is hidden, not deleted.** Everything Waly hears and says is
   still saved in the project's conversation, so builds, Stars and history keep working
   behind the scenes. Version 1 keeps a **"Classic view"** item in the project's menu
   as a safety net. Once Waly covers everything, we remove it.
2. **Tap means quick.** ⌥ only counts as a tap if you press and release it on its own,
   within about a third of a second, without touching another key. So ⌥ shortcuts and
   typing special characters (⌥E for é) keep working.
3. **Waly only works while Orion is the front app.** Tapping ⌥ in Safari does nothing.
   This avoids a scary "Orion wants to monitor your keyboard" permission.
4. **Docs you write are saved with the project.** Dropped files are added to the
   project the same way chat attachments are today.
5. **Terminal opens in the project's linked code folder**, or your home folder if there
   isn't one.

---

## How it works (for the builders)

### Where it lives

- New folder `apps/mac/Sources/Orion/Workspace/` for the SwiftUI views and AppKit
  glue. Pure logic (no AppKit) goes in `Sources/OrionAppCore/Workspace/` so it can be
  unit-tested in `Tests/OrionAppCoreTests/`.
- `ProjectScreen` stays as the "Classic view". The detail column shows
  `WorkspaceScreen` for a project unless `FrameModel.classicProjectView` is true
  (per project, saved in `UserDefaults`).
- The brand still applies: `packages/orion-design-system` tokens and the flat rule (no
  offset shadows, depth from colour only). See **Look and feel** below for the font,
  icons and art.

### Look and feel (font, icons, art)

- **Font: Segoe UI**, with **Selawik** as the font Orion actually ships. Segoe UI is
  Microsoft's and its licence doesn't allow bundling it in an app. Selawik is
  Microsoft's own open-source (SIL OFL) stand-in, drawn to match Segoe UI's shapes and
  widths. Bundle Selawik Regular, Semibold and Bold (`selawk`, `selawksb`, `selawkb`
  from the [1.01 release](https://github.com/microsoft/Selawik/releases/tag/1.01)), and
  ask for `Segoe UI` first, so Macs that have Segoe installed show it. The terminal
  keeps a monospace font. The pixel Silkscreen labels from the first mockups are
  dropped; small labels are Segoe/Selawik Bold in capitals.
- **Your art** lives in `assets/brand/workspace/`:
  - `waly-wand.svg`: Waly appears on summons. The planned cursor uses the mirrored SVG, with the hot spot at the star.
  - `tool-docs.svg`, `tool-canvas.svg` and `tool-browser.svg` make up the floating
    palette’s earlier illustrated version. The current strip uses monochrome pixel icons. Terminal
    remains implemented and is disabled in the workspace.
  - The **Orion logo stays as it is**. The wand is Waly only.
  - They ship as SVG in `apps/mac/Sources/Orion/Resources/Workspace/` and load like the
    provider marks (`NSImage(contentsOf:)` reads SVG), so they stay crisp at any size.
- **Every other icon is Phosphor (bold weight), pixelated.** The design system already
  carries Phosphor's shapes (`OrionIcon` / `PhosphorPaths`). It gains the bold weight, and
  `PixelIcon` draws each icon onto a 16×16 grid at runtime, keeping only the squares
  more than ~43% covered. The toolbar uses the regular outlines for thinner glyphs.
  `PixelIconView` shows them at 16, 32 or 48 pt only (whole
  multiples), never in between. Phosphor is MIT-licensed.

### Pure logic in OrionAppCore (unit-tested)

| Type | Job |
|---|---|
| `PaneLayout` | Given open tools in order (max 4), returns the frames: 1 full; 2 halves; 3 = first opened is the left column, the other two stacked; 4 = 2×2. Gap and corner radius come from tokens. |
| `PaneShortcut` | `(key, focusedPane?, openTools) → .open(tool) / .flash(tool) / .ignore`. Ignores when a pane has focus, when ⌘ or ⌃ is held, or when the key isn't D/C/O. An already-open tool flashes. |
| `OptionTapDetector` | Event-driven state machine. Inputs are flagsChanged (option down or up, other modifiers), keyDown, mouseDown and timestamps. It emits `.tap` only for option down then up within 350 ms with nothing else between. Left and right ⌥ both count. |
| `DropClassifier` | Item → `.file(URL)`, `.githubRepo(owner, repo, URL)`, `.webLink(URL)`, `.text(String)`. GitHub means `github.com/<owner>/<repo>[/…]`. |
| `WalyState` | The nine states and their legal transitions, plus a timeout for each one (Done → Resting after 2 s, Didn't catch that → Resting after 3 s). |
| `WalyReplyStyle` | Agent message → `.bubble` (question, suggestion or needs-you) or `.pill` (anything else, shortened to the first sentence and at most 60 characters). Uses the existing Star status first and only falls back to "ends with ?". |

### The workspace view (`WorkspaceScreen`)

- The dotted workspace holds project navigation and the panes laid out by
  `PaneLayout`, or `EmptyStateKeyboard` when there are none. The three available tools sit in
  `WorkspaceToolPalette`, an overlay that contracts into the Orion mark without resizing the panes. Tooltips show shortcuts
  and the button background indicates which tools are open. Click a tool or drag it
  from the palette onto the workspace to open its pane. Releasing a drag over
  the palette or outside the workspace leaves the panes as they were. A plain X
  closes each pane from its top-right corner. The drop highlight, `WalyLayer`, and the
  planned `CircleOverlay` layer above the workspace.
- **Pane focus.** `@FocusState` per pane. The workspace root is focusable, and when it
  has focus, `onKeyPress` routes D/C/O through `PaneShortcut`. Clicking empty space or
  pressing esc puts focus back on the root. The focused pane gets an Orion blue outline.
- **Panes:**
  - **Docs.** A writing pad: title and body as a plain `TextEditor`, saved as Markdown
    in the project's local workspace store. When a file was dropped, it shows a
    `QLPreviewView` in an `NSViewRepresentable` instead (`QuickLook` is already imported
    by `ProjectScreen`).
  - **Canvas.** The existing web canvas board, moved out of `ProjectScreen`'s side
    panel into a pane. Reuse the same `WKWebView` and the `canvasPreviews` overlay so
    Build previews and live edit keep working.
  - **Browser.** A SwiftUI WebKit view with an address and search field. Classic
    view’s “Run it” action continues to open Build previews in the system browser.
  - **Terminal (disabled).** [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm)
    (`LocalProcessTerminalView`, MIT licence, a new SwiftPM dependency) running the
    user's login shell in `~`. Starting in the linked Build folder is a follow-up
    once Build exposes that folder to the native app.
- **Drop and paste.** `.onDrop(of: [.fileURL, .url, .plainText])` on the whole
  workspace. ⌘V while the root has focus reads the pasteboard. Both go through
  `DropClassifier`, open the right pane, then set Waly to **Needs you** with the bubble
  "What do you want me to do with <name>?" when Waly is summoned. Plain text opens in a temporary Docs
  preview so it does not replace the saved draft. Dropped files are staged with the same
  upload path as `ChatComposer` (around `ChatComposer.swift:299`), so they become
  attachments on the next request. Answering Waly by voice arrives in Part 2.

### Waly input (`Workspace/Waly/`)

- **⌥ tap.** A local `NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown])`
  feeds `OptionTapDetector`. The monitor is local, so there's no Accessibility
  permission and it only fires while Orion is in front. The first tap → **Summoned** →
  **Listening**. A second tap → send. esc → cancel.
- **Waly cursor.** `NSCursor(image: wandFlipped, hotSpot: starTip)`, pushed on summon and
  popped on send or cancel. The flipped wand puts the star at the top-left, so it reads
  as a pointer. The live transcript pill follows the mouse 30 pt right and 26 pt down
  from the cursor.
- **Speech.** `WalyListener` uses macOS 26 `SpeechAnalyzer` + `SpeechTranscriber`
  (on-device, volatile results for live text, final results on stop), fed by
  `AVAudioEngine`'s input node. If the language model asset isn't installed yet, it uses
  `AssetInventory` to download it once on first summon, with a "Getting Waly's ears
  ready…" pill. It drives the star's glow from the input level.
- **Permissions.** Add `NSMicrophoneUsageDescription` and
  `NSSpeechRecognitionUsageDescription` to `AppBundle/Info.plist`. Add
  `com.apple.security.device.audio-input` to `AppBundle/Orion.entitlements`, which is
  required under the hardened runtime that `scripts/build-app.sh` signs with.
- **Circle.** While Listening, `CircleOverlay` (a transparent `NSView` above the panes)
  captures drags as an Orion blue polyline. On send, it takes the bounding box of each stroke,
  finds the pane under it, and captures a picture:
  - web panes (Canvas, Browser): `WKWebView.takeSnapshot(with:)` limited to the rect;
  - native panes: `bitmapImageRepForCachingDisplay` and `cacheDisplay`.

  For the Canvas and Browser, it also asks the page what's under the centre of the
  circle: the canvas node ID, or for a live preview, the element and source location
  from the existing canvas live-edit resolver (`PreviewEditor` and `edit-helper.mjs`).
  The trail fades 600 ms after sending.

### Sending and replies

- `WalyRequest` builds the message body as the transcript plus a short context block
  that the user never sees:
  `Open panes: Docs(brief.pdf, focused), Canvas. Circled: Canvas node hero-cta; Browser element app/page.tsx:41.`
  It's sent with the existing `FrameModel.sendStream(_:provider:model:attachmentIDs:starTaskID:build:)`,
  with circle snapshots and dropped files as attachments. It goes to the project's
  current room, so the agent, Stars and builds behave exactly as with chat today.
  Snapshots are images. If the build path still carries text only (the live-edit spec
  noted this), they go only to chat (non-build) requests until build attachments
  exist, and the element and source text always goes.
- **Local "open" intents**, handled before sending so they feel instant: an utterance
  that starts with *open / show / new* plus *doc, canvas, browser, terminal* opens that
  pane. Anything left over is sent.
- **Opening panes from replies.** A reply that adds canvas screens opens Canvas. A
  build preview opens Browser. Waly moves to that pane while **Working**.
- **Replies.** `WalyReplyWatcher` watches `frame.visibleStream` for the first agent
  message after the request, and for Star status changes. The status sets Waly's state:
  working → Working, needs_you → Needs you, done → Done, stuck → Didn't catch that
  ("I got stuck. Tap ⌥ to tell me more"). The message text goes through
  `WalyReplyStyle` to the bubble or the pill. The bubble types itself out at about
  40 characters a second, stays until your next ⌥ tap, and **has no buttons**. The
  pill fades after 4 s.
- **Spoken replies (setting, off by default).** `AVSpeechSynthesizer` reads the bubble
  or pill text. A mute toggle sits in Settings.

### Delivery order (built in parallel where marked)

**Part 1: workspace without voice**
1. `PaneLayout`, `PaneShortcut`, `DropClassifier`, `EmptyStateTour` with tests (one task).
2. `WorkspaceScreen` shell: dock, pane slots, focus model, the Classic view switch.
   *Needs 1.*
3. In parallel after 2: **(a)** the empty-state keyboard · **(b)** the Docs pane ·
   **(c)** the Browser pane · **(d)** the Terminal pane (adds SwiftTerm) · **(e)** the
   Canvas pane (move it out of the side panel).
4. Drop and paste routing, plus Waly's Needs-you bubble for "What do you want me to
   do with it?". *Needs 2, 3b, 3c.*

**Part 2: Waly**
5. In parallel: **(a)** `OptionTapDetector` + `WalyState` + `WalyReplyStyle` with tests ·
   **(b)** `WalyListener` (speech) + permissions · **(c)** the pixel art: wand, flipped
   cursor, nine state animations.
6. The summon flow: tap → cursor → live transcript pill → tap to send or esc to cancel.
   *Needs 5a–c.*
7. `CircleOverlay` + snapshots + element resolution. *Needs 6, 3e.*
8. `WalyRequest` send, local open intents, `WalyReplyWatcher`, bubble and pill, the
   spoken-reply setting. *Needs 6.*

### Testing

- **Unit (OrionAppCoreTests):** every type in the logic table above. Include ⌥ held for
  500 ms (no tap), ⌥E (no tap), left and right ⌥, shortcut ignored while a pane has
  focus, flash when the tool is already open, GitHub versus plain
  link versus file, and the bubble/pill split for question, needs_you and plain
  messages.
- **By hand (in `docs/runbooks/orion-mac.md`):** first-run permission prompts; saying
  no to the microphone; the transcript appearing live; circling a Canvas node and a live
  preview element; dropping a PDF, a link and a GitHub URL; typing "cot" inside Docs
  without opening tools; Reduce Motion; Classic view still working.

### Self-review notes

- **Risk: ⌥ is also a typing key.** The 350 ms "nothing else between" rule keeps ⌥E, ⌥→
  and ⌥-click working. Tested as unit cases.
- **Risk: snapshots of web views.** `cacheDisplay` doesn't capture `WKWebView` content,
  so web panes use `takeSnapshot`. That's specified above.
- **Risk: build requests may not accept images yet.** Handled by sending element and
  source text, with images only where supported. Called out, not hidden.
- **Moving the Canvas out of the side panel** is the most likely place to break existing
  features (preview frames, live edit). That's why it's its own task (3e) and on the
  manual checklist.
- **Open question for later, not blocking:** the window chrome (sidebar versus tabs).
  This spec doesn't change it.
- **Follow-up (not in Part 2):** circling the Canvas sends a picture but not the canvas node ID, and
  circling a live Build preview doesn't yet ask `PreviewEditor` for the source location. Both need a
  small "what's at this point" call in the web board and the preview overlay.
- **Follow-up (not in Part 2):** Waly stands where you sent from; it doesn't yet fly to a pane it opened.
