# Orion (Mac app)

The Orion Mac app opens Orion Online in a native window and includes Shelf in
the menu bar. Built for one Mac (yours); no Apple developer account.

## Install
Run `bash apps/mac/scripts/install.sh` from the repository root. It installs
the latest signed release in `~/Applications` and opens Orion. App updates are
available through Settings → Check for Updates….

## Sign in
Enter your email in Orion, then the six-digit code from the sign-in email.
Shelf connects to your workspace automatically.

## Use
- Drag any image onto the **O**, or copy an image and press **⌥⌘O**.
- Click the **O** for a note, "also add to room", and your recent saves.
- If Orion is offline, images wait and send when the connection returns.

Closing the window keeps Shelf running in the menu bar. Use **Open Orion** in
the Shelf panel to bring the window back.

## Uninstall
Quit from the panel and delete `~/Applications/Orion.app`. The shared Shelf
outbox is at `~/Library/Application Support/Orion/shelf-outbox`; keep it if
you intend to reinstall Orion. Disconnect the device in web Settings → Shelf.

## Develop
Use the repository's Node version and run `pnpm install --frozen-lockfile` at
the repository root first. The CanvasCompiler plugin uses Node and esbuild
to bundle the Canvas engine, compiler worker, theme and runtime into Orion.
The installed app does not need Node for prototype playback.

Run `swift build` and `swift test --no-parallel` in `apps/mac`. For a local app build, run
`apps/mac/scripts/build-app.sh` from the repository root. Read
`.claude/skills/swiftui-pro` first.

Taste is native: four plain-English chapters, a live sample, and picture-based editing.
Taste has a composer: type, drop files or paste links and Orion suggests changes as cards you Keep or Remove. Problems and hints appear in a small pill above the composer.

Projects are native too: one header (the project icon and name, then To-do, Canvas and Artifacts) over a single chat with Orion on the window glass. The website feeds the chat to the app, so the app needs the matching website release first.

## Workspace documents

Docs runs a bundled Tiptap editor in a dedicated WebKit view. Open a document
with the import button or by dropping a file into the workspace. Imports create
local drafts and leave the original files intact. Type `/` at the start of a
paragraph for block commands. The toolbar moves extra commands into More options
as the pane narrows.

The editor reads Markdown, Word (.doc and .docx), RTF, RTFD, OpenDocument text,
HTML, plain text, and PDFs. PDFKit extracts text and Vision recognizes scans on
the Mac. Check OCR results and complex layouts before relying on them. Unsupported
files use Quick Look. The editor blocks external image loads.

The editor source lives in `packages/docs-editor/src`. After changing it, run
`pnpm --filter @meld/docs-editor build` from the repository root and include the
generated `Resources/Workspace/editor.js` with the changes. SwiftPM bundles this
file with the app. Run `swift test` in `apps/mac` to exercise the WebKit bridge,
draft persistence, document import, and Waly edits.
