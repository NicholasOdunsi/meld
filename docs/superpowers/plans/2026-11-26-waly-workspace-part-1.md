# Waly Workspace, Part 1 (workspace, four tools, drop to open): Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In the Mac app, a project opens as the new workspace: an animated keyboard empty state, a pixel toolbox,
up to four tool panes (Docs, Canvas, Browser, Terminal) opened by D/C/O/T or the dock, and drag/paste-to-open
with Waly's resting wand asking "What do you want me to do with it?". There's no voice yet; that's Part 2.

**Architecture:** Pure rules (layout, shortcut gating, drop classification, tour timing, doc storage) live in
`OrionAppCore/Workspace` and are unit-tested with Swift Testing. SwiftUI views live in `Orion/Workspace`.
The Canvas pane reuses the app's existing `WKWebView` board, extracted from `ProjectScreen` into a shared
`CanvasBoard` view. Pixel Phosphor icons are drawn at runtime from the design system's existing Phosphor paths.

**Tech Stack:** Swift 6.2, SwiftUI + AppKit, macOS 26, Swift Testing, WebKit, QuickLookUI, SwiftTerm 1.99.x (new).

Spec: `docs/superpowers/specs/2026-11-26-waly-workspace-design.md`.

## Global Constraints

- Mac app only (`apps/mac`, `packages/orion-design-system`). Don't touch the web app.
- Platform floor stays `.macOS(.v26)`. Swift language mode 6 for every target.
- At most **4** panes. Layouts: 1 = full; 2 = side by side; 3 = first-opened tool is the full-height left column, the next two stacked on the right; 4 = 2×2.
- Shortcuts: **D** Docs, **C** Canvas, **O** Browser, **T** Terminal. They only fire when **no pane has focus** and neither ⌘ nor ⌃ is held. If the tool is already open, its pane flashes (no toast). With exactly four tools, a fifth pane can't happen; `.full` exists only as a guard and has no UI.
- Clicking empty workspace space or pressing **esc** clears pane focus.
- On drop or paste, Waly only asks **"What do you want me to do with <name>?"** It never summarises.
- Font: ask for **Segoe UI** first, then the bundled **Selawik** (OFL). Never bundle Segoe UI.
- Icons: Phosphor **bold**, pixelated on a **16×16** grid, drawn only at 16, 32 or 48 pt.
- Art: the user's SVGs in `assets/brand/workspace/` (`waly-wand`, `tool-docs`, `tool-canvas`, `tool-browser`, `tool-terminal`). The Orion logo is unchanged.
- Flat rule: no drop or offset shadows. Depth comes from colour only. Gold accent is `OrionColor.summerYellow`.
- Spacing and radius come from `OrionSpacing` / `OrionRadius` tokens. Raw numbers are allowed only for pixel-grid maths and for the fixed component sizes this plan spells out (header 34 pt, dock art 46 pt, key 30 pt, dot grid 22 pt and the like). Don't invent new ones.
- The old chat screen (`ProjectScreen`) stays reachable as **Classic view**. Don't delete it.
- Tests: `cd apps/mac && swift test`; design system: `cd packages/orion-design-system && swift test`.

## File map

| File | Responsibility |
|---|---|
| `apps/mac/Sources/OrionAppCore/Workspace/WorkspaceTool.swift` | The four tools, their keys and titles |
| `apps/mac/Sources/OrionAppCore/Workspace/WorkspacePanes.swift` | Open/close/flash rules + `PaneShortcut` gating |
| `apps/mac/Sources/OrionAppCore/Workspace/PaneLayout.swift` | Pane rectangles for 1–4 panes |
| `apps/mac/Sources/OrionAppCore/Workspace/DropClassifier.swift` | File / GitHub repo / web link / text |
| `apps/mac/Sources/OrionAppCore/Workspace/EmptyStateTour.swift` | Keyboard tour steps and timing |
| `apps/mac/Sources/OrionAppCore/Workspace/WorkspaceDocStore.swift` | Per-project doc pad on disk |
| `packages/orion-design-system/.../Icons/PixelIcon.swift` | Rasterise a Phosphor icon to a 16×16 grid; `PixelIconView` |
| `packages/orion-design-system/.../Typography/OrionFont.swift` (+ `FontRegistration.swift`) | `OrionFont.ui(size:weight:)` with Segoe → Selawik |
| `apps/mac/Sources/Orion/Workspace/WorkspaceArt.swift` + `Resources/Workspace/*.svg` | Load the user's art |
| `apps/mac/Sources/Orion/Workspace/WorkspaceModel.swift` | Observable per-project workspace state |
| `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift` | Root view: background, panes, dock, Waly, drop |
| `apps/mac/Sources/Orion/Workspace/ToolDock.swift` | Bottom toolbox |
| `apps/mac/Sources/Orion/Workspace/PaneChrome.swift` | Pane header (icon, title, key, close) + focus ring + flash |
| `apps/mac/Sources/Orion/Workspace/EmptyStateKeyboard.swift` | Animated keyboard |
| `apps/mac/Sources/Orion/Workspace/Panes/DocsPane.swift` | Writing pad + QuickLook viewer |
| `apps/mac/Sources/Orion/Workspace/Panes/BrowserPane.swift` | `WKWebView` + URL field |
| `apps/mac/Sources/Orion/Workspace/Panes/TerminalPane.swift` | SwiftTerm local shell |
| `apps/mac/Sources/Orion/Project/CanvasBoard.swift` | Web board + live previews, shared by ProjectScreen and the Canvas pane |
| `apps/mac/Sources/Orion/Workspace/WalyLayer.swift` | Resting wand + speech bubble (static text in Part 1) |

---

### Task 1: Workspace rules in OrionAppCore

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Workspace/WorkspaceTool.swift`, `WorkspacePanes.swift`, `PaneLayout.swift`, `DropClassifier.swift`, `EmptyStateTour.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/WorkspaceRulesTests.swift`

**Interfaces:**
- Produces:
  - `public enum WorkspaceTool: String, CaseIterable, Codable, Sendable { case docs, canvas, browser, terminal }` with `key: Character`, `title: String`, `init?(key: Character)`
  - `public enum PaneShortcutResult: Equatable, Sendable { case open(WorkspaceTool), flash(WorkspaceTool), full, ignore }`
  - `public struct WorkspacePanes: Equatable, Sendable { public private(set) var tools: [WorkspaceTool]; public mutating func request(_ tool: WorkspaceTool) -> PaneShortcutResult; public mutating func close(_ tool: WorkspaceTool); public static func shortcut(key: Character, commandOrControl: Bool, focusedPane: WorkspaceTool?) -> WorkspaceTool? }`
  - `public enum PaneLayout { public static let maxPanes = 4; public static func frames(count: Int, in size: CGSize, gap: CGFloat) -> [CGRect] }`
  - `public enum DroppedItem: Equatable, Sendable { case file(URL), githubRepo(owner: String, repo: String, url: URL), webLink(URL), text(String) }` with `tool: WorkspaceTool` and `displayName: String`; `public enum DropClassifier { static func classify(fileURL: URL) -> DroppedItem; static func classify(text: String) -> DroppedItem }`
  - `public enum EmptyStateTour { public struct Step: Equatable, Sendable { keyLabel, keyID, title, detail: String; tool: WorkspaceTool? }; static let steps: [Step]; static let interval: Double; static func step(atElapsed: Double, reduceMotion: Bool) -> Step }`

- [ ] **Step 1: Write the failing tests**

```swift
// apps/mac/Tests/OrionAppCoreTests/WorkspaceRulesTests.swift
import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct WorkspaceRulesTests {
    // MARK: tools and shortcuts
    @Test func lettersMapToTools() {
        #expect(WorkspaceTool(key: "d") == .docs)
        #expect(WorkspaceTool(key: "C") == .canvas)
        #expect(WorkspaceTool(key: "o") == .browser)
        #expect(WorkspaceTool(key: "t") == .terminal)
        #expect(WorkspaceTool(key: "x") == nil)
    }

    @Test func shortcutOnlyWhenNothingFocusedAndNoCommandOrControl() {
        #expect(WorkspacePanes.shortcut(key: "d", commandOrControl: false, focusedPane: nil) == .docs)
        #expect(WorkspacePanes.shortcut(key: "d", commandOrControl: false, focusedPane: .docs) == nil)
        #expect(WorkspacePanes.shortcut(key: "c", commandOrControl: false, focusedPane: .terminal) == nil)
        #expect(WorkspacePanes.shortcut(key: "c", commandOrControl: true, focusedPane: nil) == nil)
    }

    @Test func requestOpensFlashesAndCapsAtFour() {
        var panes = WorkspacePanes()
        #expect(panes.request(.docs) == .open(.docs))
        #expect(panes.request(.docs) == .flash(.docs))
        #expect(panes.request(.canvas) == .open(.canvas))
        #expect(panes.request(.browser) == .open(.browser))
        #expect(panes.request(.terminal) == .open(.terminal))
        #expect(panes.tools == [.docs, .canvas, .browser, .terminal])
        #expect(panes.request(.browser) == .flash(.browser))
        panes.close(.canvas)
        #expect(panes.tools == [.docs, .browser, .terminal])
        #expect(panes.request(.canvas) == .open(.canvas))
        #expect(panes.tools.last == .canvas)
    }

    // MARK: layout
    @Test func layoutsForOneToFour() {
        let size = CGSize(width: 1000, height: 600)
        #expect(PaneLayout.frames(count: 0, in: size, gap: 10).isEmpty)
        #expect(PaneLayout.frames(count: 1, in: size, gap: 10) == [CGRect(x: 0, y: 0, width: 1000, height: 600)])
        #expect(PaneLayout.frames(count: 2, in: size, gap: 10) == [
            CGRect(x: 0, y: 0, width: 495, height: 600), CGRect(x: 505, y: 0, width: 495, height: 600)])
        #expect(PaneLayout.frames(count: 3, in: size, gap: 10) == [
            CGRect(x: 0, y: 0, width: 495, height: 600),
            CGRect(x: 505, y: 0, width: 495, height: 295), CGRect(x: 505, y: 305, width: 495, height: 295)])
        #expect(PaneLayout.frames(count: 4, in: size, gap: 10) == [
            CGRect(x: 0, y: 0, width: 495, height: 295), CGRect(x: 505, y: 0, width: 495, height: 295),
            CGRect(x: 0, y: 305, width: 495, height: 295), CGRect(x: 505, y: 305, width: 495, height: 295)])
        #expect(PaneLayout.frames(count: 5, in: size, gap: 10).count == 4)
    }

    // MARK: drops
    @Test func classifiesGitHubRepoLinks() {
        let item = DropClassifier.classify(text: "  https://github.com/acme/starlight/tree/main  ")
        #expect(item == .githubRepo(owner: "acme", repo: "starlight",
                                    url: URL(string: "https://github.com/acme/starlight/tree/main")!))
        #expect(item.tool == .browser)
        #expect(item.displayName == "acme/starlight")
    }

    @Test func gitHubWithoutRepoIsAPlainLink() {
        #expect(DropClassifier.classify(text: "https://github.com/acme") == .webLink(URL(string: "https://github.com/acme")!))
    }

    @Test func classifiesWebLinksTextAndFiles() {
        #expect(DropClassifier.classify(text: "orion.dev/pricing") == .webLink(URL(string: "https://orion.dev/pricing")!))
        #expect(DropClassifier.classify(text: "make a landing page") == .text("make a landing page"))
        let file = URL(fileURLWithPath: "/tmp/brief.pdf")
        #expect(DropClassifier.classify(fileURL: file) == .file(file))
        #expect(DroppedItem.file(file).tool == .docs)
        #expect(DroppedItem.file(file).displayName == "brief.pdf")
        #expect(DroppedItem.text("hi").tool == .docs)
    }

    // MARK: tour
    @Test func tourCyclesThroughOptionThenDCOT() {
        #expect(EmptyStateTour.steps.map(\.keyID) == ["option", "d", "c", "o", "t"])
        #expect(EmptyStateTour.step(atElapsed: 0, reduceMotion: false).keyID == "option")
        #expect(EmptyStateTour.step(atElapsed: EmptyStateTour.interval * 1.5, reduceMotion: false).keyID == "d")
        #expect(EmptyStateTour.step(atElapsed: EmptyStateTour.interval * 5, reduceMotion: false).keyID == "option")
        #expect(EmptyStateTour.step(atElapsed: 99, reduceMotion: true).keyID == "option")
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd apps/mac && swift test --filter WorkspaceRulesTests`
Expected: FAIL to compile ("cannot find 'WorkspaceTool' in scope").

- [ ] **Step 3: Write the implementation**

```swift
// apps/mac/Sources/OrionAppCore/Workspace/WorkspaceTool.swift
/// The four tools a workspace can show. The letter is the empty-workspace shortcut.
public enum WorkspaceTool: String, CaseIterable, Codable, Sendable {
    case docs, canvas, browser, terminal

    public var key: Character {
        switch self {
        case .docs: "d"
        case .canvas: "c"
        case .browser: "o"
        case .terminal: "t"
        }
    }

    public var title: String {
        switch self {
        case .docs: "Docs"
        case .canvas: "Canvas"
        case .browser: "Browser"
        case .terminal: "Terminal"
        }
    }

    public init?(key: Character) {
        guard let tool = Self.allCases.first(where: { $0.key == Character(key.lowercased()) }) else { return nil }
        self = tool
    }
}
```

```swift
// apps/mac/Sources/OrionAppCore/Workspace/WorkspacePanes.swift
public enum PaneShortcutResult: Equatable, Sendable {
    case open(WorkspaceTool), flash(WorkspaceTool), full, ignore
}

/// Which tools are open, in the order they were opened (the order drives the layout).
public struct WorkspacePanes: Equatable, Sendable {
    public private(set) var tools: [WorkspaceTool]

    public init(tools: [WorkspaceTool] = []) { self.tools = Array(tools.prefix(PaneLayout.maxPanes)) }

    public mutating func request(_ tool: WorkspaceTool) -> PaneShortcutResult {
        if tools.contains(tool) { return .flash(tool) }
        guard tools.count < PaneLayout.maxPanes else { return .full }
        tools.append(tool)
        return .open(tool)
    }

    public mutating func close(_ tool: WorkspaceTool) { tools.removeAll { $0 == tool } }

    /// A letter only opens a tool when no pane has focus (so typing in Docs or
    /// working in the Canvas never triggers it) and no ⌘/⌃ is held.
    public static func shortcut(key: Character, commandOrControl: Bool, focusedPane: WorkspaceTool?) -> WorkspaceTool? {
        guard !commandOrControl, focusedPane == nil else { return nil }
        return WorkspaceTool(key: key)
    }
}
```

```swift
// apps/mac/Sources/OrionAppCore/Workspace/PaneLayout.swift
import CoreGraphics

/// Rectangles for 1–4 panes inside `size`, top-left origin.
public enum PaneLayout {
    public static let maxPanes = 4

    public static func frames(count: Int, in size: CGSize, gap: CGFloat) -> [CGRect] {
        let n = min(max(count, 0), maxPanes)
        let halfW = (size.width - gap) / 2
        let halfH = (size.height - gap) / 2
        let right = halfW + gap
        let lower = halfH + gap
        switch n {
        case 0: return []
        case 1: return [CGRect(origin: .zero, size: size)]
        case 2: return [CGRect(x: 0, y: 0, width: halfW, height: size.height),
                        CGRect(x: right, y: 0, width: halfW, height: size.height)]
        case 3: return [CGRect(x: 0, y: 0, width: halfW, height: size.height),
                        CGRect(x: right, y: 0, width: halfW, height: halfH),
                        CGRect(x: right, y: lower, width: halfW, height: halfH)]
        default: return [CGRect(x: 0, y: 0, width: halfW, height: halfH),
                         CGRect(x: right, y: 0, width: halfW, height: halfH),
                         CGRect(x: 0, y: lower, width: halfW, height: halfH),
                         CGRect(x: right, y: lower, width: halfW, height: halfH)]
        }
    }
}
```

```swift
// apps/mac/Sources/OrionAppCore/Workspace/DropClassifier.swift
import Foundation

public enum DroppedItem: Equatable, Sendable {
    case file(URL)
    case githubRepo(owner: String, repo: String, url: URL)
    case webLink(URL)
    case text(String)

    /// Where the item opens.
    public var tool: WorkspaceTool {
        switch self {
        case .file, .text: .docs
        case .githubRepo, .webLink: .browser
        }
    }

    /// What Waly calls it in "What do you want me to do with …?"
    public var displayName: String {
        switch self {
        case .file(let url): url.lastPathComponent
        case .githubRepo(let owner, let repo, _): "\(owner)/\(repo)"
        case .webLink(let url): url.host() ?? url.absoluteString
        case .text: "this text"
        }
    }
}

public enum DropClassifier {
    public static func classify(fileURL: URL) -> DroppedItem { .file(fileURL) }

    public static func classify(text raw: String) -> DroppedItem {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains(" "), !text.contains("\n"), text.contains(".") else { return .text(text) }
        let withScheme = text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://") ? text : "https://\(text)"
        guard let url = URL(string: withScheme), let host = url.host()?.lowercased(), host.contains(".") else {
            return .text(text)
        }
        if host == "github.com" || host == "www.github.com" {
            let parts = url.path().split(separator: "/").map(String.init)
            if parts.count >= 2 { return .githubRepo(owner: parts[0], repo: parts[1], url: url) }
        }
        return .webLink(url)
    }
}
```

```swift
// apps/mac/Sources/OrionAppCore/Workspace/EmptyStateTour.swift
/// The empty workspace's keyboard: one key lights up at a time with a line explaining it.
public enum EmptyStateTour {
    public struct Step: Equatable, Sendable {
        public let keyLabel: String
        public let keyID: String
        public let title: String
        public let detail: String
        public let tool: WorkspaceTool?
    }

    public static let interval: Double = 2.3

    public static let steps: [Step] = [
        Step(keyLabel: "⌥", keyID: "option", title: "Summon Waly",
             detail: "Tap Option, then talk. Waly becomes your cursor, so you can point while you speak. Tap again to send.",
             tool: nil),
        Step(keyLabel: "D", keyID: "d", title: "Docs", detail: "Write, or drop a file to read it", tool: .docs),
        Step(keyLabel: "C", keyID: "c", title: "Canvas", detail: "Draw and design screens", tool: .canvas),
        Step(keyLabel: "O", keyID: "o", title: "Browser", detail: "Open any website or your running app", tool: .browser),
        Step(keyLabel: "T", keyID: "t", title: "Terminal", detail: "Run commands and code", tool: .terminal),
    ]

    /// Reduce Motion holds the first step still.
    public static func step(atElapsed elapsed: Double, reduceMotion: Bool) -> Step {
        guard !reduceMotion, elapsed > 0 else { return steps[0] }
        return steps[Int(elapsed / interval) % steps.count]
    }
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd apps/mac && swift test --filter WorkspaceRulesTests`
Expected: all 9 tests PASS.

- [ ] **Step 5: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Workspace apps/mac/Tests/OrionAppCoreTests/WorkspaceRulesTests.swift
git commit -m "Workspace rules: tools, panes, layout, drop classifier, keyboard tour"
```

---

### Task 2: Design system: pixel Phosphor icons and Segoe UI / Selawik

**Files:**
- Modify: `packages/orion-design-system/scripts/generate-phosphor-icons.mjs` (add the `bold` weight + new icons)
- Regenerate: `packages/orion-design-system/Sources/OrionDesignSystem/Icons/PhosphorPaths.swift`
- Modify: `packages/orion-design-system/Sources/OrionDesignSystem/Icons/OrionIcon.swift`
- Create: `packages/orion-design-system/Sources/OrionDesignSystem/Icons/PixelIcon.swift`
- Add: `packages/orion-design-system/Sources/OrionDesignSystem/Resources/Fonts/Selawik-Regular.ttf`, `Selawik-Semibold.ttf`, `Selawik-Bold.ttf`, `Selawik-OFL.txt`
- Modify: `.../Typography/FontRegistration.swift`, `.../Typography/OrionFont.swift`
- Delete: `scripts/pixelate-phosphor.mjs` (mockup-only; replaced by runtime rasterising)
- Test: `packages/orion-design-system/Tests/OrionDesignSystemTests/PixelIconTests.swift`, extend `IconTests.swift`

**Interfaces:**
- Produces:
  - `OrionIcon.Weight` gains `.bold`. New cases: `fileArrowUp, microphone, magnifyingGlass, arrowClockwise, caretLeft, caretRight, link, githubLogo, lock, arrowUp, speakerHigh, speakerSlash, question, check, warning`
  - `public enum PixelIcon { @MainActor public static func pixels(_ icon: OrionIcon, grid: Int = 16) -> [Bool] }` (row-major, top row first)
  - `public struct PixelIconView: View { public init(_ icon: OrionIcon, scale: Int = 1) }` (draws 16×scale pt, foreground style)
  - `public enum OrionUIWeight: Sendable { case regular, semibold, bold }` and `OrionFont.ui(size: CGFloat, weight: OrionUIWeight = .regular) -> Font`

- [ ] **Step 1: Add the bold weight and new icons to the generator**

In `generate-phosphor-icons.mjs`, add to `ICONS`:

```js
  fileArrowUp: "file-arrow-up",
  microphone: "microphone",
  magnifyingGlass: "magnifying-glass",
  arrowClockwise: "arrow-clockwise",
  caretLeft: "caret-left",
  caretRight: "caret-right",
  link: "link",
  githubLogo: "github-logo",
  lock: "lock",
  arrowUp: "arrow-up",
  speakerHigh: "speaker-high",
  speakerSlash: "speaker-slash",
  question: "question",
  check: "check",
  warning: "warning",
```

Change `pathData` so the file name follows the weight (`regular` → `name`, `fill` → `name-fill`, `bold` → `name-bold`):

```js
function pathData(weight, file) {
  const name = weight === "regular" ? file : `${file}-${weight}`;
```

Add a third table to the generated Swift (after `fill`):

```js
    static let bold: [OrionIcon: String] = [
${lines("bold")}
    ]
```

- [ ] **Step 2: Regenerate the paths**

```bash
mkdir -p /tmp/phosphor && cd /tmp/phosphor && npm pack @phosphor-icons/core@2 --silent && tar xzf phosphor-icons-core-*.tgz
cd -  # back to the repo root
node packages/orion-design-system/scripts/generate-phosphor-icons.mjs /tmp/phosphor/package/assets
```

Expected: `Wrote 57 icons.`

- [ ] **Step 3: Update `OrionIcon`**

Add the 15 new cases to the `case` lines (any order). Change the weight enum and the lookup:

```swift
    /// Phosphor weights Orion uses: regular for resting, fill for selected, bold for pixel icons.
    public enum Weight: Sendable { case regular, fill, bold }
```

```swift
        let table = switch weight {
        case .regular: PhosphorPaths.regular
        case .fill: PhosphorPaths.fill
        case .bold: PhosphorPaths.bold
        }
        let data = table[self] ?? ""
```

In `IconTests.everyIconHasBothWeightsInsideTheGrid`, loop over `[.regular, .fill, .bold]`.

- [ ] **Step 4: Write the failing pixel-icon tests**

```swift
// packages/orion-design-system/Tests/OrionDesignSystemTests/PixelIconTests.swift
import Testing
@testable import OrionDesignSystem

@MainActor
struct PixelIconTests {
    @Test func everyIconLightsSomePixelsButNotAll() {
        for icon in OrionIcon.allCases {
            let lit = PixelIcon.pixels(icon).filter { $0 }.count
            #expect(lit > 4, "\(icon) is nearly empty")
            #expect(lit < 16 * 16, "\(icon) is solid")
        }
    }

    @Test func xIsMirrorSymmetric() {
        let p = PixelIcon.pixels(.x)
        for row in 0..<16 { for col in 0..<16 { #expect(p[row * 16 + col] == p[row * 16 + (15 - col)]) } }
    }

    @Test func houseRoofIsAtTheTop() {
        let p = PixelIcon.pixels(.house)
        let topHalf = p[0..<128].filter { $0 }.count
        let topRow = p[0..<16].filter { $0 }.count
        #expect(topHalf > 0)
        #expect(topRow <= 4, "the roof's peak is narrow, so the top row must not be wide")
    }
}
```

Run: `cd packages/orion-design-system && swift test --filter PixelIconTests`
Expected: FAIL to compile ("cannot find 'PixelIcon'").

- [ ] **Step 5: Implement `PixelIcon`**

```swift
// packages/orion-design-system/Sources/OrionDesignSystem/Icons/PixelIcon.swift
import CoreGraphics
import SwiftUI

/// Phosphor (bold) drawn onto a coarse grid and kept as hard squares, so the
/// icons match Orion's pixel art. Rasterised once per icon and cached.
public enum PixelIcon {
    @MainActor private static var cache: [String: [Bool]] = [:]

    /// Row-major, top row first. A pixel is lit when the antialiased coverage passes ~43%.
    @MainActor
    public static func pixels(_ icon: OrionIcon, grid: Int = 16) -> [Bool] {
        let key = "\(icon.rawValue)-\(grid)"
        if let cached = cache[key] { return cached }
        var alpha = [UInt8](repeating: 0, count: grid * grid)
        alpha.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: grid, height: grid, bitsPerComponent: 8,
                                          bytesPerRow: grid, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return }
            let scale = CGFloat(grid) / OrionIcon.gridSize
            // SVG is y-down; flip so memory row 0 is the icon's top row.
            context.translateBy(x: 0, y: CGFloat(grid))
            context.scaleBy(x: scale, y: -scale)
            context.addPath(icon.path(.bold).cgPath)
            context.fillPath()
        }
        let lit = alpha.map { $0 > 110 }
        cache[key] = lit
        return lit
    }
}

/// A pixel icon at 16 × `scale` points, filled with the foreground style.
public struct PixelIconView: View {
    private let icon: OrionIcon
    private let scale: Int

    public init(_ icon: OrionIcon, scale: Int = 1) {
        self.icon = icon
        self.scale = max(1, min(scale, 3))
    }

    public var body: some View {
        let lit = PixelIcon.pixels(icon)
        let side = CGFloat(16 * scale)
        Canvas { context, _ in
            var path = Path()
            for index in lit.indices where lit[index] {
                path.addRect(CGRect(x: CGFloat(index % 16 * scale), y: CGFloat(index / 16 * scale),
                                    width: CGFloat(scale), height: CGFloat(scale)))
            }
            context.fill(path, with: .foreground)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}
```

(`OrionIcon.path(_:)` and `gridSize` are `internal`, which is fine inside the package.)

Run: `cd packages/orion-design-system && swift test`
Expected: PASS (including `IconTests` with `.bold`).

- [ ] **Step 6: Add Selawik and `OrionFont.ui`**

```bash
mkdir -p /tmp/selawik && cd /tmp/selawik && curl -sfLO https://github.com/microsoft/Selawik/releases/download/1.01/Selawik_Release.zip && unzip -oq Selawik_Release.zip
cd -
F=packages/orion-design-system/Sources/OrionDesignSystem/Resources/Fonts
cp /tmp/selawik/selawk.ttf  $F/Selawik-Regular.ttf
cp /tmp/selawik/selawksb.ttf $F/Selawik-Semibold.ttf
cp /tmp/selawik/selawkb.ttf $F/Selawik-Bold.ttf
gh api repos/microsoft/Selawik/contents/LICENSE.txt --jq .content | base64 -d > $F/Selawik-OFL.txt
```

In `FontRegistration.swift` extend the resource list:

```swift
        for resource in ["SpaceGrotesk-Bold", "Manrope-Regular", "Manrope-Bold",
                         "Selawik-Regular", "Selawik-Semibold", "Selawik-Bold"] {
```

Append to `OrionFont.swift`:

```swift
public enum OrionUIWeight: Sendable { case regular, semibold, bold }

public extension OrionFont {
    /// The workspace font: Segoe UI when the Mac has it, otherwise bundled Selawik
    /// (Microsoft's open-licence match). Segoe UI itself is never bundled.
    @MainActor
    static func ui(size: CGFloat, weight: OrionUIWeight = .regular) -> Font {
        let (segoe, selawik, fallback): (String, String, Font.Weight) = switch weight {
        case .regular: ("SegoeUI", "Selawik-Regular", .regular)
        case .semibold: ("SegoeUI-Semibold", "Selawik-Semibold", .semibold)
        case .bold: ("SegoeUI-Bold", "Selawik-Bold", .bold)
        }
        if isInstalled(segoe) { return .custom(segoe, fixedSize: size) }
        return resolvedFont(name: FontRegistration.names[selawik], size: size, weight: fallback)
    }

    @MainActor private static var installed: [String: Bool] = [:]

    @MainActor
    private static func isInstalled(_ postScriptName: String) -> Bool {
        if let known = installed[postScriptName] { return known }
        let font = CTFontCreateWithName(postScriptName as CFString, 12, nil)
        let found = CTFontCopyPostScriptName(font) as String == postScriptName
        installed[postScriptName] = found
        return found
    }
}
```

Add `import CoreText` at the top of `OrionFont.swift`.

Add a test to `BrandTests.swift`:

```swift
    @MainActor @Test func selawikIsRegistered() {
        _ = OrionFont.ui(size: 13)
        #expect(FontRegistration.names["Selawik-Regular"] != nil)
        #expect(FontRegistration.names["Selawik-Bold"] != nil)
    }
```

Run: `cd packages/orion-design-system && swift test` → PASS.

- [ ] **Step 7: Remove the mockup script and commit**

```bash
git rm scripts/pixelate-phosphor.mjs
git add packages/orion-design-system
git commit -m "Design system: bold Phosphor, pixel icons, Segoe UI with bundled Selawik"
```

---

### Task 3: Workspace screen shell (model, panes, dock, focus, Classic view)

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/WorkspaceArt.swift`, `WorkspaceModel.swift`, `WorkspaceScreen.swift`, `ToolDock.swift`, `PaneChrome.swift`
- Create: `apps/mac/Sources/Orion/Resources/Workspace/` (copy of `assets/brand/workspace/*.svg`)
- Modify: `apps/mac/Package.swift` (resources), `apps/mac/Sources/Orion/Window/OrionRootView.swift:57-58`, `apps/mac/Sources/Orion/Frame/FrameModel.swift` (Classic view flag)
- Test: `apps/mac/Tests/OrionTests/WorkspaceModelTests.swift`

**Interfaces:**
- Consumes: Task 1 types; Task 2 `PixelIconView`, `OrionFont.ui`.
- Produces:
  - `enum WorkspaceArt { case wand, docs, canvas, browser, terminal; @MainActor static func image(_ art: WorkspaceArt) -> NSImage?; static func tool(_ tool: WorkspaceTool) -> WorkspaceArt }`
  - `@MainActor @Observable final class WorkspaceModel { var panes: WorkspacePanes; var focused: WorkspaceTool?; private(set) var flashing: WorkspaceTool?; var waly: WalyMessage?; func request(_ tool: WorkspaceTool); func close(_ tool: WorkspaceTool); func clearFocus() }`
  - `struct WalyMessage: Equatable { let text: String; let style: Style; enum Style { case bubble, pill } }`
  - `FrameModel.isClassicProjectView: Bool` (per project, persisted) and `FrameModel.workspace(for projectID: String) -> WorkspaceModel`
  - `struct WorkspaceScreen: View { init(frame: FrameModel, webView: WKWebView) }`
  - `WorkspaceScreen.paneContent(_ tool:)` switch that later tasks fill in (Docs, Browser, Terminal, Canvas)

- [ ] **Step 1: Copy the art and register it as a resource**

```bash
mkdir -p apps/mac/Sources/Orion/Resources/Workspace
cp assets/brand/workspace/*.svg apps/mac/Sources/Orion/Resources/Workspace/
```

In `apps/mac/Package.swift`, change the `Orion` target's resources:

```swift
            resources: [.copy("Resources/ProviderMarks"), .copy("Resources/PreviewEdit"), .copy("Resources/Workspace")],
```

- [ ] **Step 2: Write the failing model test**

```swift
// apps/mac/Tests/OrionTests/WorkspaceModelTests.swift
import Testing
import OrionAppCore
@testable import Orion

@MainActor
struct WorkspaceModelTests {
    @Test func flashesInsteadOfReopening() {
        let model = WorkspaceModel()
        model.request(.docs)
        model.request(.docs)
        #expect(model.flashing == .docs)
        #expect(model.panes.tools == [.docs])
        model.request(.canvas); model.request(.browser); model.request(.terminal)
        #expect(model.panes.tools == [.docs, .canvas, .browser, .terminal])
        model.close(.docs)
        model.request(.docs)
        #expect(model.panes.tools == [.canvas, .browser, .terminal, .docs])
    }

    @Test func closingTheFocusedPaneClearsFocus() {
        let model = WorkspaceModel()
        model.request(.docs)
        model.focused = .docs
        model.close(.docs)
        #expect(model.focused == nil)
    }

    @Test func artExistsForEveryTool() {
        for tool in WorkspaceTool.allCases { #expect(WorkspaceArt.image(WorkspaceArt.tool(tool)) != nil) }
        #expect(WorkspaceArt.image(.wand) != nil)
    }
}
```

Run: `cd apps/mac && swift test --filter WorkspaceModelTests` → FAIL ("cannot find 'WorkspaceModel'").

- [ ] **Step 3: Implement `WorkspaceArt` and `WorkspaceModel`**

```swift
// apps/mac/Sources/Orion/Workspace/WorkspaceArt.swift
import AppKit
import OrionAppCore

/// The user's pixel art (assets/brand/workspace), shipped as SVG and loaded the
/// same way provider marks are (see ProviderMark.swift).
enum WorkspaceArt: String {
    case wand = "waly-wand", docs = "tool-docs", canvas = "tool-canvas", browser = "tool-browser", terminal = "tool-terminal"

    static func tool(_ tool: WorkspaceTool) -> WorkspaceArt {
        switch tool {
        case .docs: .docs
        case .canvas: .canvas
        case .browser: .browser
        case .terminal: .terminal
        }
    }

    @MainActor private static var cache: [WorkspaceArt: NSImage] = [:]

    @MainActor
    static func image(_ art: WorkspaceArt) -> NSImage? {
        if let cached = cache[art] { return cached }
        let roots = [Bundle.main.resourceURL, Bundle.main.bundleURL].compactMap { $0 }
        for root in roots {
            guard let bundle = Bundle(url: root.appendingPathComponent("OrionMac_Orion.bundle")),
                  let url = bundle.url(forResource: art.rawValue, withExtension: "svg", subdirectory: "Workspace"),
                  let image = NSImage(contentsOf: url) else { continue }
            cache[art] = image
            return image
        }
        return nil
    }
}
```

> If `artExistsForEveryTool` fails under `swift test` because the test runner's `Bundle.main` is the xctest
> host, add `Bundle.module` as a first root (`[Bundle.module.resourceURL] + roots`), which works for both.

```swift
// apps/mac/Sources/Orion/Workspace/WorkspaceModel.swift
import Observation
import OrionAppCore

struct WalyMessage: Equatable {
    enum Style: Equatable { case bubble, pill }
    let text: String
    let style: Style
}

/// One project's workspace: open panes, which pane has keyboard focus, and what Waly is saying.
@MainActor @Observable
final class WorkspaceModel {
    var panes = WorkspacePanes()
    var focused: WorkspaceTool?
    private(set) var flashing: WorkspaceTool?
    var waly: WalyMessage?
    /// Item dropped into Docs; Task 4 shows it in QuickLook.
    var droppedFile: URL?
    /// URL the Browser pane should show next.
    var browserURL: URL?
    /// Attachment IDs staged for Waly's next request (Part 2 sends them).
    var pendingAttachmentIDs: [String] = []

    func request(_ tool: WorkspaceTool) {
        switch panes.request(tool) {
        case .flash(let tool):
            flashing = tool
            Task { try? await Task.sleep(for: .milliseconds(700)); if flashing == tool { flashing = nil } }
        case .full, .open, .ignore:
            break
        }
    }

    func close(_ tool: WorkspaceTool) {
        panes.close(tool)
        if focused == tool { focused = nil }
        if tool == .docs { droppedFile = nil }
    }

    func clearFocus() { focused = nil }
}
```

Run the test → PASS.

- [ ] **Step 4: Add Classic view and per-project workspaces to `FrameModel`**

Inside `FrameModel` (near the other per-project dictionaries around line 111):

```swift
    @ObservationIgnored private var workspaces: [String: WorkspaceModel] = [:]

    /// Each project keeps its own open panes while the app runs.
    func workspace(for projectID: String) -> WorkspaceModel {
        if let existing = workspaces[projectID] { return existing }
        let model = WorkspaceModel()
        workspaces[projectID] = model
        return model
    }

    private static let classicProjectsKey = "classicViewProjectIDs"
    private(set) var classicProjectIDs: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: FrameModel.classicProjectsKey) ?? []) {
        didSet { UserDefaults.standard.set(Array(classicProjectIDs), forKey: Self.classicProjectsKey) }
    }

    /// The old chat screen, kept as a safety net while the workspace replaces it.
    var isClassicProjectView: Bool {
        get { currentProject.map { classicProjectIDs.contains($0.id) } ?? false }
        set {
            guard let id = currentProject?.id else { return }
            if newValue { classicProjectIDs.insert(id) } else { classicProjectIDs.remove(id) }
        }
    }
```

In `OrionRootView.swift`, replace the `.project` case (line 57-58):

```swift
            case .project:
                if frame.isClassicProjectView {
                    ProjectScreen(frame: frame, webView: webView)
                } else {
                    WorkspaceScreen(frame: frame, webView: webView)
                }
```

Add a menu command so Classic view can be toggled. In `FrameCommands.swift`, inside the existing View/Project command group, add:

```swift
            Toggle("Classic View", isOn: Binding(get: { frame.isClassicProjectView },
                                                 set: { frame.isClassicProjectView = $0 }))
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(frame.currentProject == nil)
```

(Match how `FrameCommands` already reaches `frame`. If commands go through `FrameCommanding`, add `toggleClassicView()` there instead, following the existing pattern for sidebar toggling.)

- [ ] **Step 5: Pane chrome, dock and the screen**

```swift
// apps/mac/Sources/Orion/Workspace/PaneChrome.swift
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// A pane's header (art, title, shortcut letter, close) around its content,
/// with a soft gold ring while focused and a gold pulse when flashed.
struct PaneChrome<Content: View>: View {
    let tool: WorkspaceTool
    let isFocused: Bool
    let isFlashing: Bool
    let close: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    private var gold: Color { OrionColor.summerYellow.color }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: OrionSpacing.xs) {
                if let art = WorkspaceArt.image(WorkspaceArt.tool(tool)) {
                    Image(nsImage: art).resizable().interpolation(.none).scaledToFit().frame(width: 16, height: 16)
                }
                Text(tool.title).font(OrionFont.ui(size: 12, weight: .semibold))
                Text(String(tool.key).uppercased())
                    .font(OrionFont.ui(size: 10, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .padding(.horizontal, OrionSpacing.xxs)
                    .overlay(RoundedRectangle(cornerRadius: OrionRadius.small / 2)
                        .stroke(OrionColorRole.border.resolve(in: scheme)))
                Spacer()
                Button(action: close) { PixelIconView(.x) }
                    .buttonStyle(.plain)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .accessibilityLabel("Close \(tool.title)")
            }
            .padding(.horizontal, OrionSpacing.sm)
            .frame(height: 34)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(OrionColorRole.surface.resolve(in: scheme))
        .clipShape(RoundedRectangle(cornerRadius: OrionRadius.medium))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.medium)
                .stroke(gold.opacity(isFlashing ? 1 : (isFocused ? 0.7 : 0)), lineWidth: 2)
                .animation(.easeInOut(duration: OrionMotion.standard).repeatCount(isFlashing ? 3 : 1, autoreverses: true),
                           value: isFlashing)
        }
    }
}
```

```swift
// apps/mac/Sources/Orion/Workspace/ToolDock.swift
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The pixel toolbox at the bottom. A gold pip marks open tools; hover shows the letter.
struct ToolDock: View {
    let open: [WorkspaceTool]
    let highlighted: WorkspaceTool?
    let choose: (WorkspaceTool) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.lg) {
            ForEach(WorkspaceTool.allCases, id: \.self) { tool in
                DockButton(tool: tool, isOpen: open.contains(tool), isHighlighted: highlighted == tool) { choose(tool) }
            }
        }
        .padding(.horizontal, OrionSpacing.lg)
        .padding(.top, OrionSpacing.xs)
        .padding(.bottom, OrionSpacing.xxs)
        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: RoundedRectangle(cornerRadius: OrionRadius.large))
    }
}

private struct DockButton: View {
    let tool: WorkspaceTool
    let isOpen: Bool
    let isHighlighted: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: OrionSpacing.xxs) {
                if let art = WorkspaceArt.image(WorkspaceArt.tool(tool)) {
                    Image(nsImage: art).resizable().interpolation(.none).scaledToFit().frame(width: 46, height: 46)
                        .offset(y: hovering || isHighlighted ? -8 : 0)
                        .animation(.snappy(duration: OrionMotion.standard), value: hovering || isHighlighted)
                }
                Rectangle().fill(isOpen ? OrionColor.summerYellow.color : .clear).frame(width: 6, height: 3)
            }
            .overlay(alignment: .topTrailing) {
                Text(String(tool.key).uppercased())
                    .font(OrionFont.ui(size: 9, weight: .bold))
                    .padding(.horizontal, OrionSpacing.xxs)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: OrionRadius.small / 2))
                    .opacity(hovering || isHighlighted ? 1 : 0)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("\(tool.title) (\(String(tool.key).uppercased()))")
        .accessibilityLabel(tool.title)
    }
}
```

```swift
// apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift
import OrionAppCore
import OrionDesignSystem
import SwiftUI
import WebKit

/// A project's workspace: up to four tool panes over a dotted surface, the
/// pixel toolbox, and Waly. Replaces the chat screen (Classic view keeps it).
struct WorkspaceScreen: View {
    @Bindable var frame: FrameModel
    let webView: WKWebView
    @FocusState private var rootFocused: Bool
    @Environment(\.colorScheme) private var scheme

    private var model: WorkspaceModel? { frame.currentProject.map { frame.workspace(for: $0.id) } }

    var body: some View {
        if let model {
            content(model)
        }
    }

    private func content(_ model: WorkspaceModel) -> some View {
        ZStack(alignment: .bottom) {
            DottedBackground()
                .contentShape(.rect)
                .onTapGesture { model.clearFocus(); rootFocused = true }
            GeometryReader { geometry in
                let rects = PaneLayout.frames(count: model.panes.tools.count, in: geometry.size, gap: OrionSpacing.xs)
                ZStack(alignment: .topLeading) {
                    if model.panes.tools.isEmpty {
                        EmptyStatePlaceholder()   // Task 4 replaces with EmptyStateKeyboard()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                    ForEach(Array(model.panes.tools.enumerated()), id: \.element) { index, tool in
                        let rect = rects[index]
                        PaneChrome(tool: tool, isFocused: model.focused == tool, isFlashing: model.flashing == tool,
                                   close: { model.close(tool) }) {
                            paneContent(tool, model: model)
                        }
                        .simultaneousGesture(TapGesture().onEnded { model.focused = tool })
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                }
                .animation(.snappy(duration: OrionMotion.standard), value: model.panes.tools)
            }
            .padding(OrionSpacing.md)
            .padding(.bottom, 0)
            ToolDock(open: model.panes.tools, highlighted: nil) { model.request($0) }
                .padding(.bottom, OrionSpacing.md)
        }
        .font(OrionFont.ui(size: 13))
        .focusable()
        .focused($rootFocused)
        .focusEffectDisabled()
        .onAppear { rootFocused = true }
        .onKeyPress(phases: .down) { press in
            if press.key == .escape { model.clearFocus(); rootFocused = true; return .handled }
            guard let character = press.characters.first,
                  let tool = WorkspacePanes.shortcut(key: character,
                                                     commandOrControl: press.modifiers.contains(.command) || press.modifiers.contains(.control),
                                                     focusedPane: model.focused)
            else { return .ignored }
            model.request(tool)
            return .handled
        }
    }

    /// Tasks 5–8 replace each placeholder with the real pane.
    @ViewBuilder
    func paneContent(_ tool: WorkspaceTool, model: WorkspaceModel) -> some View {
        switch tool {
        case .docs, .canvas, .browser, .terminal:
            Text(tool.title).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct EmptyStatePlaceholder: View {
    var body: some View { Text("Press D, C, O or T").foregroundStyle(.secondary) }
}

/// The dotted surface from the mockups (22 pt grid, faint dots). Colour only, no shadows.
struct DottedBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Canvas { context, size in
            let dot = OrionColorRole.border.resolve(in: scheme).opacity(0.5)
            var y: CGFloat = OrionSpacing.xs
            while y < size.height {
                var x: CGFloat = OrionSpacing.xs
                while x < size.width {
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2, height: 2)), with: .color(dot))
                    x += 22
                }
                y += 22
            }
        }
        .background(OrionColorRole.canvas.resolve(in: scheme))
        .accessibilityHidden(true)
    }
}
```

- [ ] **Step 6: Build and check by hand**

Run: `cd apps/mac && swift build && swift test`
Expected: build succeeds; all tests PASS.

Then `scripts/build-app.sh` (or the README's local run) and check:
- Opening a project shows the dotted workspace and dock, not the chat.
- D/C/O/T open placeholder panes in the 1/2/3/4 layouts. Closing one re-flows the rest.
- Clicking inside a pane gives it a gold ring, and then D does nothing. esc clears the ring and D works again.
- Pressing a letter for an open tool flashes that pane.
- ⇧⌘K toggles Classic view (the old chat screen).

- [ ] **Step 7: Commit**

```bash
git add apps/mac
git commit -m "Workspace shell: panes, dock, focus-gated shortcuts, Classic view"
```

---

### Task 4: Empty-state keyboard

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/EmptyStateKeyboard.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift` (swap `EmptyStatePlaceholder` for `EmptyStateKeyboard`, pass the highlighted tool to `ToolDock`)

**Interfaces:**
- Consumes: `EmptyStateTour` (Task 1), `OrionFont.ui` (Task 2), `ToolDock(highlighted:)` (Task 3).
- Produces: `struct EmptyStateKeyboard: View { init(onStep: (EmptyStateTour.Step) -> Void) }`

- [ ] **Step 1: Implement the keyboard**

```swift
// apps/mac/Sources/Orion/Workspace/EmptyStateKeyboard.swift
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// A drawn Mac keyboard that lights one key at a time (⌥, D, C, O, T) with a
/// line above explaining it. Holds still on ⌥ under Reduce Motion.
struct EmptyStateKeyboard: View {
    var onStep: (EmptyStateTour.Step) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var start = Date()

    private static let rows: [[(String, CGFloat)]] = [
        [("`", 1)] + "1234567890".map { (String($0), 1) } + [("-", 1), ("=", 1), ("⌫", 1.5)],
        [("⇥", 1.5)] + "QWERTYUIOP".map { (String($0), 1) } + [("[", 1), ("]", 1), ("\\", 1)],
        [("⇪", 1.8)] + "ASDFGHJKL".map { (String($0), 1) } + [(";", 1), ("'", 1), ("↩", 1.8)],
        [("⇧", 2.3)] + "ZXCVBNM".map { (String($0), 1) } + [(",", 1), (".", 1), ("/", 1), ("⇧", 2.3)],
        [("fn", 1), ("⌃", 1), ("⌥", 1.1), ("⌘", 1.4), (" ", 5.4), ("⌘", 1.4), ("⌥", 1.1), ("◀ ▲▼ ▶", 3)],
    ]

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.25)) { context in
            let step = EmptyStateTour.step(atElapsed: context.date.timeIntervalSince(start), reduceMotion: reduceMotion)
            VStack(spacing: OrionSpacing.md) {
                VStack(spacing: OrionSpacing.xs) {
                    HStack(spacing: OrionSpacing.xs) {
                        Text(step.keyLabel)
                            .font(OrionFont.ui(size: 15, weight: .bold))
                            .foregroundStyle(OrionColor.black.color)
                            .padding(.horizontal, OrionSpacing.xs).padding(.vertical, OrionSpacing.xxs / 2)
                            .background(OrionColor.summerYellow.color, in: RoundedRectangle(cornerRadius: OrionRadius.small))
                        Text(step.title).font(OrionFont.ui(size: 22, weight: .semibold))
                    }
                    Text(step.detail).font(OrionFont.ui(size: 13))
                        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                }
                .id(step.keyID)
                .transition(.opacity)
                .animation(.easeInOut(duration: OrionMotion.standard), value: step.keyID)
                keyboard(lit: step.keyID)
                Text("or **drop a file, a link or a GitHub repo** anywhere")
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            .onChange(of: step.keyID, initial: true) { _, _ in onStep(step) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Press Option to summon Waly. D opens Docs, C Canvas, O Browser, T Terminal. Or drop a file, link or GitHub repo.")
    }

    private func keyboard(lit: String) -> some View {
        VStack(spacing: 5) {
            ForEach(Self.rows.indices, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(Self.rows[row].indices, id: \.self) { index in
                        let (label, width) = Self.rows[row][index]
                        key(label, width: width, lit: isLit(label, row: row, index: index, lit: lit))
                    }
                }
            }
        }
        .padding(OrionSpacing.xs + 2)
        .frame(width: 560)
        .overlay(RoundedRectangle(cornerRadius: OrionRadius.medium + 4).stroke(OrionColorRole.borderStrong.resolve(in: scheme), lineWidth: 2))
    }

    /// Only the left ⌥ lights for "option" (row 4, index 2).
    private func isLit(_ label: String, row: Int, index: Int, lit: String) -> Bool {
        lit == "option" ? (row == 4 && index == 2) : label.lowercased() == lit
    }

    private func key(_ label: String, width: CGFloat, lit: Bool) -> some View {
        Text(label)
            .font(OrionFont.ui(size: 9))
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .foregroundStyle(lit ? OrionColor.black.color : OrionColorRole.textSecondary.resolve(in: scheme))
            .background(lit ? OrionColor.summerYellow.color : OrionColorRole.surface.resolve(in: scheme),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(OrionColorRole.border.resolve(in: scheme)))
            .offset(y: lit ? 1 : 0)
            .layoutPriority(Double(width))
            .frame(minWidth: 0, idealWidth: 30 * width, maxWidth: 30 * width)
            .animation(.snappy(duration: OrionMotion.quick), value: lit)
    }
}
```

- [ ] **Step 2: Wire it in**

In `WorkspaceScreen`, add `@State private var tourTool: WorkspaceTool?`, replace `EmptyStatePlaceholder()` with
`EmptyStateKeyboard { tourTool = $0.tool }`, pass `highlighted: model.panes.tools.isEmpty ? tourTool : nil` to
`ToolDock`, and delete the `EmptyStatePlaceholder` struct.

- [ ] **Step 3: Check by hand**

Run the app with no panes open. The caption and lit key cycle through ⌥, D, C, O, T every ~2.3 s, and the matching dock
icon lifts. Turn on System Settings → Accessibility → Display → Reduce motion: it holds on ⌥.

- [ ] **Step 4: Commit**

```bash
git add apps/mac/Sources/Orion/Workspace
git commit -m "Workspace: animated keyboard empty state"
```

---

### Task 5: Docs pane (writing pad + dropped-file viewer)

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Workspace/WorkspaceDocStore.swift`, `apps/mac/Sources/Orion/Workspace/Panes/DocsPane.swift`
- Modify: `WorkspaceScreen.paneContent` (`.docs` case)
- Test: `apps/mac/Tests/OrionAppCoreTests/WorkspaceDocStoreTests.swift`

**Interfaces:**
- Produces: `public struct WorkspaceDoc: Codable, Equatable, Sendable { public var title: String; public var body: String; public static let empty }`, `public struct WorkspaceDocStore { public init(root: URL); public func load(projectID: String) -> WorkspaceDoc; public func save(_ doc: WorkspaceDoc, projectID: String) throws; public static var standard: WorkspaceDocStore }`, `struct DocsPane: View { init(projectID: String, droppedFile: Binding<URL?>, focused: Bool) }`

- [ ] **Step 1: Failing store test**

```swift
// apps/mac/Tests/OrionAppCoreTests/WorkspaceDocStoreTests.swift
import Foundation
import Testing
@testable import OrionAppCore

struct WorkspaceDocStoreTests {
    private func tempStore() -> WorkspaceDocStore {
        WorkspaceDocStore(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    }

    @Test func missingDocIsEmptyUntitled() {
        #expect(tempStore().load(projectID: "p1") == .empty)
        #expect(WorkspaceDoc.empty.title == "")
    }

    @Test func savesAndLoadsPerProject() throws {
        let store = tempStore()
        try store.save(WorkspaceDoc(title: "Plan", body: "Line one\nLine two"), projectID: "p1")
        #expect(store.load(projectID: "p1") == WorkspaceDoc(title: "Plan", body: "Line one\nLine two"))
        #expect(store.load(projectID: "p2") == .empty)
    }

    @Test func projectIDsCannotEscapeTheFolder() throws {
        let store = tempStore()
        try store.save(WorkspaceDoc(title: "x", body: ""), projectID: "../evil")
        #expect(store.load(projectID: "../evil").title == "x")
        #expect(!FileManager.default.fileExists(atPath: store.root.deletingLastPathComponent().appending(path: "evil.json").path()))
    }
}
```

Run: `cd apps/mac && swift test --filter WorkspaceDocStoreTests` → FAIL.

- [ ] **Step 2: Implement the store**

```swift
// apps/mac/Sources/OrionAppCore/Workspace/WorkspaceDocStore.swift
import Foundation

public struct WorkspaceDoc: Codable, Equatable, Sendable {
    public var title: String
    public var body: String
    public init(title: String, body: String) { self.title = title; self.body = body }
    public static let empty = WorkspaceDoc(title: "", body: "")
}

/// One writing pad per project, as JSON under Application Support/Orion/Workspaces.
public struct WorkspaceDocStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    public static var standard: WorkspaceDocStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return WorkspaceDocStore(root: support.appending(path: "Orion/Workspaces", directoryHint: .isDirectory))
    }

    private func file(_ projectID: String) -> URL {
        let safe = projectID.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? String($0) : "_" }.joined()
        return root.appending(path: "\(safe).json")
    }

    public func load(projectID: String) -> WorkspaceDoc {
        guard let data = try? Data(contentsOf: file(projectID)),
              let doc = try? JSONDecoder().decode(WorkspaceDoc.self, from: data) else { return .empty }
        return doc
    }

    public func save(_ doc: WorkspaceDoc, projectID: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(doc).write(to: file(projectID), options: .atomic)
    }
}
```

Run → PASS.

- [ ] **Step 3: The pane**

```swift
// apps/mac/Sources/Orion/Workspace/Panes/DocsPane.swift
import OrionAppCore
import OrionDesignSystem
import Quartz
import SwiftUI

/// A dropped file shows in QuickLook; otherwise a simple "Untitled" writing pad, saved as you type.
struct DocsPane: View {
    let projectID: String
    @Binding var droppedFile: URL?
    @State private var doc = WorkspaceDoc.empty
    @State private var loaded = false
    @Environment(\.colorScheme) private var scheme
    private let store = WorkspaceDocStore.standard

    var body: some View {
        Group {
            if let droppedFile {
                VStack(spacing: 0) {
                    HStack {
                        Button { self.droppedFile = nil } label: {
                            HStack(spacing: OrionSpacing.xxs) { PixelIconView(.caretLeft); Text("Your doc") }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Text(droppedFile.lastPathComponent).foregroundStyle(.secondary)
                    }
                    .font(OrionFont.ui(size: 12))
                    .padding(OrionSpacing.xs)
                    QuickLookView(url: droppedFile)
                }
            } else {
                pad
            }
        }
        .task(id: projectID) { doc = store.load(projectID: projectID); loaded = true }
        .onChange(of: doc) { _, new in if loaded { try? store.save(new, projectID: projectID) } }
    }

    private var pad: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            TextField("Untitled", text: $doc.title)
                .textFieldStyle(.plain)
                .font(OrionFont.ui(size: 44, weight: .bold))
            if doc.body.isEmpty {
                HStack(spacing: OrionSpacing.xs) {
                    Text("Start typing or")
                    Button(action: importFile) {
                        HStack(spacing: OrionSpacing.xxs) { PixelIconView(.fileArrowUp); Text("import a file") }
                            .padding(.horizontal, OrionSpacing.xs).padding(.vertical, OrionSpacing.xxs)
                            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: RoundedRectangle(cornerRadius: OrionRadius.small))
                    }
                    .buttonStyle(.plain)
                }
                .font(OrionFont.ui(size: 14))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            TextEditor(text: $doc.body)
                .font(OrionFont.ui(size: 15))
                .scrollContentBackground(.hidden)
        }
        .padding(.horizontal, OrionSpacing.xl)
        .padding(.top, OrionSpacing.lg)
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        if panel.runModal() == .OK { droppedFile = panel.url }
    }
}

private struct QuickLookView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) != url as NSURL { view.previewItem = url as NSURL }
    }
}
```

In `WorkspaceScreen.paneContent`, add before the placeholder case:

```swift
        case .docs:
            DocsPane(projectID: frame.currentProject?.id ?? "", droppedFile: Binding(get: { model.droppedFile }, set: { model.droppedFile = $0 }))
```

and remove `.docs` from the placeholder case list.

- [ ] **Step 4: Check by hand, then commit**

Open Docs, type a title and a body, switch project and come back: the text is still there. Use "import a file" with a PDF:
it shows in QuickLook, and "‹ Your doc" goes back. Typing "cot" in the body opens no tools.

```bash
git add apps/mac
git commit -m "Workspace: Docs pane (writing pad + QuickLook)"
```

---

### Task 6: Browser pane

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/Panes/BrowserPane.swift`
- Modify: `WorkspaceScreen.paneContent` (`.browser` case)

**Interfaces:**
- Consumes: `WorkspaceModel.browserURL` (Task 3), `DropClassifier.classify(text:)` (Task 1).
- Produces: `struct BrowserPane: View { init(url: Binding<URL?>) }`

- [ ] **Step 1: Implement**

```swift
// apps/mac/Sources/Orion/Workspace/Panes/BrowserPane.swift
import OrionAppCore
import OrionDesignSystem
import SwiftUI
import WebKit

/// A plain web view with an address field. Typing text that isn't a link searches the web.
struct BrowserPane: View {
    @Binding var url: URL?
    @State private var address = ""
    @State private var page = WebPage()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: OrionSpacing.xs) {
                Button { page.reload() } label: { PixelIconView(.arrowClockwise) }.buttonStyle(.plain)
                PixelIconView(page.url?.scheme == "https" ? .lock : .globe)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                TextField("Search or type a URL", text: $address)
                    .textFieldStyle(.plain)
                    .onSubmit(go)
            }
            .font(OrionFont.ui(size: 12))
            .padding(.horizontal, OrionSpacing.sm).padding(.vertical, OrionSpacing.xs)
            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: RoundedRectangle(cornerRadius: OrionRadius.small))
            .padding(OrionSpacing.xs)
            WebView(page)
        }
        .onChange(of: url, initial: true) { _, new in
            guard let new else { return }
            address = new.absoluteString
            page.load(URLRequest(url: new))
        }
        .onChange(of: page.url) { _, new in if let new { address = new.absoluteString } }
    }

    private func go() {
        switch DropClassifier.classify(text: address) {
        case .webLink(let link), .githubRepo(_, _, let link):
            url = link
        default:
            var search = URLComponents(string: "https://duckduckgo.com/")!
            search.queryItems = [URLQueryItem(name: "q", value: address)]
            url = search.url
        }
    }
}
```

> `WebPage` / `WebView` are the macOS 26 SwiftUI WebKit API. If `page.reload()` isn't available in the installed
> SDK, use `page.load(URLRequest(url: page.url!))`.

In `paneContent`:

```swift
        case .browser:
            BrowserPane(url: Binding(get: { model.browserURL }, set: { model.browserURL = $0 }))
```

- [ ] **Step 2: Check by hand, then commit**

Open Browser, type `apple.com` and press return: the page loads and the lock icon shows. Type `pixel art` and press
return: DuckDuckGo results load. Keys typed in the address field open no tools.

```bash
git add apps/mac
git commit -m "Workspace: Browser pane"
```

---

### Task 7: Terminal pane (SwiftTerm)

**Files:**
- Modify: `apps/mac/Package.swift` (dependency)
- Create: `apps/mac/Sources/Orion/Workspace/Panes/TerminalPane.swift`
- Modify: `WorkspaceScreen.paneContent` (`.terminal` case)

**Interfaces:**
- Consumes: `FrameModel.buildPreview.meldRoot` is **not** the project folder. Use the linked build folder if Build mode
  recorded one, otherwise `FileManager.default.homeDirectoryForCurrentUser`.
- Produces: `struct TerminalPane: View { init(directory: URL) }`

- [ ] **Step 1: Add the dependency**

In `apps/mac/Package.swift` `dependencies:` add
`.package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.99.4"),`
and to the `Orion` target's `dependencies:` add `.product(name: "SwiftTerm", package: "SwiftTerm"),`.

Run: `cd apps/mac && swift package resolve && swift build` → succeeds.

- [ ] **Step 2: Implement**

```swift
// apps/mac/Sources/Orion/Workspace/Panes/TerminalPane.swift
import AppKit
import SwiftTerm
import SwiftUI

/// A real login shell on this Mac. Waly may suggest commands but never types here (spec, "will not do").
struct TerminalPane: NSViewRepresentable {
    let directory: URL

    func makeNSView(context: Context) -> LocalProcessTerminalView {
        let view = LocalProcessTerminalView(frame: .zero)
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = .clear
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.append("PWD=\(directory.path)")
        view.startProcess(executable: shell, args: ["-l"], environment: env, execName: "-" + (shell as NSString).lastPathComponent,
                          currentDirectory: directory.path)
        return view
    }

    func updateNSView(_ view: LocalProcessTerminalView, context: Context) {}

    static func dismantleNSView(_ view: LocalProcessTerminalView, coordinator: ()) {
        view.terminate()
    }
}
```

> Check `startProcess`'s signature in the resolved SwiftTerm (`.build/checkouts/SwiftTerm/Sources/SwiftTerm/Mac/MacLocalTerminalView.swift`).
> If there's no `currentDirectory:` parameter, drop it and pass `args: ["-l", "-c", "cd \"\(directory.path)\" && exec $SHELL -l"]`.

In `paneContent`:

```swift
        case .terminal:
            TerminalPane(directory: FileManager.default.homeDirectoryForCurrentUser)
```

(Linking to the project's build folder is a follow-up once Build mode exposes the linked folder to the Mac app; note it in the PR.)

- [ ] **Step 3: Check by hand, then commit**

Open Terminal: a prompt appears in your home folder. `ls` works. Typing `d` or `c` in the terminal opens no tools.
Closing the pane ends the shell (`ps` from another terminal shows no leftover login shell).

```bash
git add apps/mac/Package.swift apps/mac/Package.resolved apps/mac/Sources/Orion/Workspace
git commit -m "Workspace: Terminal pane (SwiftTerm)"
```

---

### Task 8: Canvas pane (extract `CanvasBoard` from `ProjectScreen`)

**Files:**
- Create: `apps/mac/Sources/Orion/Project/CanvasBoard.swift`
- Modify: `apps/mac/Sources/Orion/Project/ProjectScreen.swift`, `apps/mac/Sources/Orion/Frame/FrameModel.swift`, `WorkspaceScreen.paneContent`

**Interfaces:**
- Produces: `struct CanvasBoard: View { init(frame: FrameModel, webView: WKWebView) }` (the board web view plus live
  preview overlays and their tracking), and `FrameModel.setWorkspaceCanvas(_ visible: Bool)`

- [ ] **Step 1: Move the board code, unchanged, into `CanvasBoard`**

Create `CanvasBoard.swift` with `struct CanvasBoard: View { @Bindable var frame: FrameModel; let webView: WKWebView }`
and **move** these members out of `ProjectScreen` into it verbatim:
- the `BoardPreviews` and `PreviewFrame` nested types (`ProjectScreen.swift:22-55`)
- `@State previewFrames`, `previewEditAvailable`, `appliedPreviewFocus`
- `positionedPreview`, `livePreview(_:)`, `previewTrackingKey`, `trackPreviewFrames()`, `exchangePreviewEdits(_:roomID:)`
- the `.task(id: previewTrackingKey) { await trackPreviewFrames() }` and `.onDisappear { frame.previewEditor.stop() }` modifiers

`CanvasBoard.body`:

```swift
    var body: some View {
        WebViewHost(webView: webView, allowsSwipeNavigation: false)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) { positionedPreview }
            .clipped()
            .task(id: previewTrackingKey) { await trackPreviewFrames() }
            .onDisappear { frame.previewEditor.stop() }
    }
```

In `ProjectScreen.webPanel`, replace the `WebViewHost(...)...clipped()` block with `CanvasBoard(frame: frame, webView: webView)`,
and delete the two moved modifiers from `ProjectScreen.body`. `canvasFocusKey` / `syncCanvasFocus` stay in `ProjectScreen`.

Run: `cd apps/mac && swift build && swift test` → PASS. Run the app in **Classic view**: Canvas, Preview in Canvas and
live edit behave exactly as before (this is a pure move).

- [ ] **Step 2: Let the workspace show the board without the side-panel behaviour**

Add to `FrameModel` (next to `togglePanel`):

```swift
    /// The workspace's Canvas pane: puts the web page on the board without
    /// touching the sidebar the way the side panel does.
    func setWorkspaceCanvas(_ visible: Bool) {
        guard (projectPanel == .canvas) != visible else { return }
        canvasPreviewFocus = nil
        projectPanel = visible ? .canvas : nil
        canvasStarID = nil
        canvasScreenID = nil
        isCanvasExpanded = false
        if let projectID = currentProject?.id { panelByProject[projectID] = projectPanel }
        guard let snapshot, let room = snapshot.currentRoomID else { return }
        navigate(to: "/\(snapshot.workspaceID)/rooms/\(room)?tab=\(visible ? "user-flows" : "conversation")")
    }
```

In `paneContent`:

```swift
        case .canvas:
            CanvasBoard(frame: frame, webView: webView)
                .onAppear { frame.setWorkspaceCanvas(true) }
                .onDisappear { frame.setWorkspaceCanvas(false) }
```

**The web view must always stay mounted.** The frame bridge posts snapshots from it, and an `NSView` can only have
one parent. `OrionRootView` skips its own hidden host for projects, so `WorkspaceScreen` must host it itself: inside
the Canvas pane when that's open, otherwise as a hidden 0×0 host. Add this to `WorkspaceScreen.content(_:)` as the
first child of the root `ZStack`:

```swift
            if !model.panes.tools.contains(.canvas) {
                WebViewHost(webView: webView)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
```

- [ ] **Step 3: Check by hand, then commit**

In the workspace, press C: the Canvas board shows inside the pane, in any layout, and you can pan and zoom it. Clicking
into it gives the pane focus, so letters go to the board, not to tool shortcuts. Open a Build Star preview from Classic
view, switch back, and open Canvas: the live preview frame is positioned correctly and the live edit pencil still works.
Close the Canvas pane, then toggle Classic view: the chat still loads.

```bash
git add apps/mac
git commit -m "Workspace: Canvas pane; extract CanvasBoard from ProjectScreen"
```

---

### Task 9: Drop and paste to open, with Waly asking

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/WalyLayer.swift`
- Modify: `WorkspaceScreen.swift` (drop, paste, Waly layer, drag highlight)

**Interfaces:**
- Consumes: `DropClassifier`, `DroppedItem` (Task 1); `WorkspaceModel.droppedFile/browserURL/waly/pendingAttachmentIDs`
  (Task 3); `FrameModel.stageStreamAttachment(_:) async -> String?` (existing, `FrameModel.swift:323`).
- Produces: `struct WalyLayer: View { init(message: WalyMessage?, parkedAt: CGPoint) }` and
  `WorkspaceModel.receive(_ item: DroppedItem)`

- [ ] **Step 1: Add `receive` to `WorkspaceModel`**

```swift
    /// Opens a dropped or pasted item in the right tool, then Waly asks what to do with it (no summary).
    func receive(_ item: DroppedItem) {
        switch item {
        case .file(let url): droppedFile = url
        case .githubRepo(_, _, let url), .webLink(let url): browserURL = url
        case .text: break
        }
        if !panes.tools.contains(item.tool) { request(item.tool) }
        waly = WalyMessage(text: "What do you want me to do with \(item.displayName)?", style: .bubble)
    }
```

Add to `WorkspaceModelTests`:

```swift
    @Test func droppingAGitHubLinkOpensBrowserAndAsks() {
        let model = WorkspaceModel()
        model.receive(DropClassifier.classify(text: "https://github.com/acme/starlight"))
        #expect(model.panes.tools == [.browser])
        #expect(model.browserURL?.absoluteString == "https://github.com/acme/starlight")
        #expect(model.waly == WalyMessage(text: "What do you want me to do with acme/starlight?", style: .bubble))
    }
```

Run: `cd apps/mac && swift test --filter WorkspaceModelTests` → PASS.

- [ ] **Step 2: Waly's resting wand and bubble**

```swift
// apps/mac/Sources/Orion/Workspace/WalyLayer.swift
import OrionDesignSystem
import SwiftUI

/// Waly resting in the corner (bobbing), with a pixel-cornered speech bubble that types
/// itself out. No buttons: in Part 2 you answer by tapping ⌥ and talking.
struct WalyLayer: View {
    let message: WalyMessage?
    @State private var shown = ""
    @State private var bob = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .top, spacing: OrionSpacing.xs) {
            if message != nil { bubble }
            if let wand = WorkspaceArt.image(.wand) {
                Image(nsImage: wand).resizable().interpolation(.none).scaledToFit().frame(width: 30, height: 70)
                    .offset(y: bob ? -6 : 0)
                    .rotationEffect(.degrees(bob ? 3 : 0))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 1.6).repeatForever(autoreverses: true), value: bob)
                    .onAppear { bob = true }
                    .accessibilityLabel("Waly")
            }
        }
        .task(id: message?.text) { await typeOut() }
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            Text("WALY").font(OrionFont.ui(size: 9, weight: .bold)).foregroundStyle(OrionColor.partyOrange.color)
            Text(shown).font(OrionFont.ui(size: 12)).foregroundStyle(OrionColor.black.color)
            Text("tap ⌥ to answer").font(OrionFont.ui(size: 10, weight: .semibold)).foregroundStyle(OrionColor.partyOrange.color)
        }
        .padding(OrionSpacing.sm)
        .frame(width: 220, alignment: .leading)
        .background(OrionColor.offWhite.color, in: PixelCornerShape(notch: 6))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message?.text ?? "")
    }

    private func typeOut() async {
        guard let text = message?.text else { shown = ""; return }
        if reduceMotion { shown = text; return }
        shown = ""
        for character in text {
            shown.append(character)
            try? await Task.sleep(for: .milliseconds(25))
            if Task.isCancelled { return }
        }
    }
}

/// A rectangle with stepped (pixel) corners.
struct PixelCornerShape: Shape {
    let notch: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let n = notch
        p.move(to: CGPoint(x: r.minX + n, y: r.minY))
        p.addLines([CGPoint(x: r.maxX - n, y: r.minY), CGPoint(x: r.maxX - n, y: r.minY + n), CGPoint(x: r.maxX, y: r.minY + n),
                    CGPoint(x: r.maxX, y: r.maxY - n), CGPoint(x: r.maxX - n, y: r.maxY - n), CGPoint(x: r.maxX - n, y: r.maxY),
                    CGPoint(x: r.minX + n, y: r.maxY), CGPoint(x: r.minX + n, y: r.maxY - n), CGPoint(x: r.minX, y: r.maxY - n),
                    CGPoint(x: r.minX, y: r.minY + n), CGPoint(x: r.minX + n, y: r.minY + n), CGPoint(x: r.minX + n, y: r.minY)])
        p.closeSubpath()
        return p
    }
}
```

> Check `OrionColor` has `partyOrange` and `offWhite` (it's used in `OrionTone`). If `partyOrange` reads poorly on
> off-white, use `OrionColor.black.color.opacity(0.6)` for the two small labels.

- [ ] **Step 3: Drop, paste and the drag highlight in `WorkspaceScreen`**

Add `@State private var isDropTargeted = false`. In `content(_:)`, overlay Waly at the bottom-right above the dock:

```swift
            WalyLayer(message: model.waly)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, OrionSpacing.lg)
                .padding(.bottom, OrionSpacing.xxl * 2)
                .allowsHitTesting(false)
            if isDropTargeted {
                RoundedRectangle(cornerRadius: OrionRadius.large)
                    .strokeBorder(OrionColor.summerYellow.color, style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
                    .background(OrionColor.summerYellow.color.opacity(0.06), in: RoundedRectangle(cornerRadius: OrionRadius.large))
                    .overlay(Text("Let go to open").font(OrionFont.ui(size: 14, weight: .bold)).foregroundStyle(OrionColor.summerYellow.color))
                    .padding(OrionSpacing.md)
                    .allowsHitTesting(false)
            }
```

Then add the modifiers on the root `ZStack`:

```swift
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $isDropTargeted) { providers in
            Task { await accept(providers, into: model) }
            return true
        }
        .onPasteCommand(of: [.fileURL, .url, .plainText]) { providers in
            guard model.focused == nil else { return }
            Task { await accept(providers, into: model) }
        }
```

and the helper:

```swift
    @MainActor
    private func accept(_ providers: [NSItemProvider], into model: WorkspaceModel) async {
        guard let provider = providers.first else { return }
        if provider.canLoadObject(ofClass: URL.self),
           let url = try? await provider.loadItem(forTypeIdentifier: "public.file-url") as? Data,
           let fileURL = URL(dataRepresentation: url, relativeTo: nil), fileURL.isFileURL {
            model.receive(DropClassifier.classify(fileURL: fileURL))
            if let id = await frame.stageStreamAttachment(fileURL) { model.pendingAttachmentIDs.append(id) }
            return
        }
        if let url = try? await provider.loadItem(forTypeIdentifier: "public.url") as? Data,
           let link = URL(dataRepresentation: url, relativeTo: nil) {
            model.receive(DropClassifier.classify(text: link.absoluteString))
            return
        }
        if let text = try? await provider.loadItem(forTypeIdentifier: "public.plain-text") as? String {
            model.receive(DropClassifier.classify(text: text))
        }
    }
```

> `loadItem` hands back `Data` for URL types on macOS. If it gives a `URL` instead in testing, accept both
> (`as? URL ?? (as? Data).flatMap { URL(dataRepresentation:…) }`).

`.onPasteCommand` only fires while the workspace root has focus. Clearing pane focus (Task 3) puts focus back on the
root, so ⌘V on the empty surface works and ⌘V inside a pane goes to that pane.

- [ ] **Step 4: Check by hand, then commit**

- Drag a PDF from Finder: a gold dashed border says "Let go to open". Dropping it opens Docs with the PDF in QuickLook,
  and Waly's bubble types "What do you want me to do with brief.pdf?".
- Copy `https://github.com/acme/starlight`, click empty space, press ⌘V: Browser opens on the repo and Waly asks about
  "acme/starlight".
- ⌘V inside the Docs body pastes text normally (no new pane).
- Dropping a second file while Docs is open replaces the viewer, and Waly asks about the new file.

```bash
git add apps/mac
git commit -m "Workspace: drop and paste to open; Waly asks what to do"
```

---

### Task 10: Runbook and spec touch-ups

**Files:**
- Modify: `docs/runbooks/orion-mac.md`, `docs/superpowers/specs/2026-11-26-waly-workspace-design.md`

- [ ] **Step 1: Add a "Workspace (Part 1)" manual checklist** to `docs/runbooks/orion-mac.md`, listing every "check by
  hand" item from Tasks 3–9 in one list.
- [ ] **Step 2: Re-read the spec against what shipped** and correct anything that changed while building (for
  example the SwiftTerm `startProcess` fallback or the Terminal folder).
- [ ] **Step 3: Commit**

```bash
git add docs
git commit -m "Docs: workspace runbook checklist; spec matches what shipped"
```

---

## Parallel execution map

- **Task 1** and **Task 2** can run in parallel. Everything else needs both.
- **Task 3** needs 1 and 2.
- After 3: **Tasks 4, 5, 6, 7 and 8 can all run in parallel**. They each touch only their own file plus one `case` line in
  `WorkspaceScreen.paneContent`, so expect small merge conflicts there and resolve them by keeping every case.
- **Task 9** needs 3, 5 and 6. **Task 10** goes last.
