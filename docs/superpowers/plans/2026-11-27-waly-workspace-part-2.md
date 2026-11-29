# Waly workspace Part 2 (voice) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make Waly real: tap ⌥ to talk, see your words beside the wand, circle things, tap ⌥ to send, and get Waly's answer back as a typing bubble or a fading pill.

**Architecture:** Pure rules (⌥ tap detection, Waly's nine states, reply style, "open X" intents, request text, reply tracking) live in `OrionAppCore/Waly/` with unit tests. The app target gets a `Workspace/Waly/` folder: `WalyListener` (Apple on-device speech), `WalyFigure` + `WalyCursor` (art and animation), `WalyController` (the summon → listen → send → reply loop, tested with a fake listener), `CircleOverlay` (drawing round things) and `WalyVoice` (optional spoken replies). `WorkspaceScreen` wires it together. Messages go out through the existing `FrameModel.sendStream`, so rooms, Stars and builds behave as they do for chat.

**Tech Stack:** Swift 6.2, SwiftUI + AppKit, macOS 26 `Speech` (`SpeechAnalyzer`, `SpeechTranscriber`, `AssetInventory`), `AVFAudio` (`AVAudioEngine`, `AVSpeechSynthesizer`), WebKit (`WKWebView.takeSnapshot`, `WebPage.exported`), swift-testing.

**Spec:** `docs/superpowers/specs/2026-11-26-waly-workspace-design.md` (sections "Waly input", "Sending and replies", Delivery order Part 2, steps 5–8).

## Global Constraints

- Mac app only (`apps/mac`). The web app does not change.
- Platform floor stays `macOS 26` (`Package.swift` `.macOS(.v26)`); Swift language mode 6; strict concurrency must compile without warnings-as-errors changes.
- No new SwiftPM dependencies.
- ⌥ counts as a tap only when pressed and released on its own within **350 ms**, nothing else between; left (keyCode 58) and right (keyCode 61) both count. The monitor is **local** (`NSEvent.addLocalMonitorForEvents`), so it only works while Orion is in front and needs no Accessibility permission.
- Waly only hears you **between two ⌥ taps**. No wake word, no always-listening.
- Speech is on-device only: `SpeechAnalyzer` + `SpeechTranscriber`. No network speech service, no realtime voice model.
- Bubble: question, suggestion or needs-you; types itself out at about **40 characters a second**; **no buttons**; stays until your next ⌥ tap (or esc).
- Pill: anything else, the first sentence, at most **60 characters**; fades after **4 s**.
- Done → Resting after **2 s**; Didn't catch that → Resting after **3 s**.
- Circle trail is Orion blue (`OrionColorRole.focus`) and fades **600 ms** after sending.
- Spoken replies are **off by default** (`UserDefaults` key `waly.speakReplies`) and use the Mac's built-in voice (`AVSpeechSynthesizer`).
- Waly never runs Terminal commands. Terminal stays disabled in the workspace (`WorkspaceTool.available == [.docs, .canvas, .browser]`).
- Brand: `packages/orion-design-system` tokens only (`OrionSpacing`, `OrionRadius`, `OrionColor`, `OrionColorRole`, `OrionFont`, `OrionMotion`). Flat rule: no offset shadows; depth from colour only. Raw numbers are allowed only for art geometry (pixel offsets, the 32×74 wand), animation timing and the constants listed above.
- Respect Reduce Motion: every repeating animation stops and the wand is drawn still.
- Permission copy (exact):
  - `NSMicrophoneUsageDescription`: `Waly listens only between your two ⌥ taps, so you can talk instead of type.`
  - `NSSpeechRecognitionUsageDescription`: `Waly turns what you say into text on this Mac.`
  - Bubble when the microphone is off: `I can't hear you yet. Turn on the microphone for Orion in System Settings → Privacy & Security → Microphone.`
  - Bubble when speech recognition is off: `I can't understand speech yet. Turn on Speech Recognition for Orion in System Settings → Privacy & Security.`
  - Bubble when the language isn't supported: `I can't understand this Mac's language yet.`
  - Pill while downloading the speech model: `Getting Waly's ears ready…`
  - Pill when nothing was heard: `Didn't catch that. Tap ⌥ and try again`
  - Pill when the star is stuck: `I got stuck. Tap ⌥ to tell me more`
  - Pill when sending failed: `I couldn't send that. Tap ⌥ to try again`
- Commands (run from `apps/mac`): build `swift build`; tests `swift test`; a single suite `swift test --filter WalyRulesTests`. The design system package tests run from `packages/orion-design-system` with `swift test`.
- Commit after each task with a plain-language subject, ending with the `Co-Authored-By` line the session gives you.

---

## File map

| File | Task | Responsibility |
|---|---|---|
| `apps/mac/Sources/OrionAppCore/Waly/OptionTapDetector.swift` | 1 | ⌥ tap state machine |
| `apps/mac/Sources/OrionAppCore/Waly/WalyState.swift` | 1 | Nine states, events, legal transitions, timeouts |
| `apps/mac/Sources/OrionAppCore/Waly/WalyReply.swift` | 1 | Bubble vs pill, pill shortening |
| `apps/mac/Sources/OrionAppCore/Waly/WalyIntent.swift` | 1 | "open canvas …" local intents |
| `apps/mac/Sources/OrionAppCore/Waly/WalyRequest.swift` | 1 | Message body: transcript + hidden context line |
| `apps/mac/Sources/OrionAppCore/Waly/WalyReplyTracker.swift` | 1 | Stream snapshots → Waly events after a send |
| `apps/mac/Tests/OrionAppCoreTests/WalyRulesTests.swift` | 1 | Unit tests for all of the above |
| `apps/mac/Sources/Orion/Workspace/Waly/WalyListener.swift` | 2 | Microphone → on-device transcript + level |
| `apps/mac/AppBundle/Info.plist`, `apps/mac/AppBundle/Orion.entitlements` | 2 | Permission strings, audio-input entitlement |
| `apps/mac/Sources/Orion/Workspace/Waly/WalyFigure.swift` | 3 | The wand drawn per state, animated |
| `apps/mac/Sources/Orion/Workspace/Waly/WalyCursor.swift` | 3 | Mirrored wand as the mouse cursor |
| `packages/orion-design-system/Sources/OrionDesignSystem/Components/OrionHatMark.swift` | 3 | Make `workingSwayTransform` and `hopPose` public for reuse |
| `apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift` | 4 | Summon loop, state, reply, timers |
| `apps/mac/Sources/Orion/Workspace/Waly/WalySpeech.swift` | 4 | Bubble typewriter, transcript pill, caption pill views |
| `apps/mac/Sources/Orion/Workspace/WalyLayer.swift` | 4 | Rewritten: figure + bubble/pill at an anchor; input observer uses `OptionTapDetector` |
| `apps/mac/Sources/Orion/Workspace/WorkspaceModel.swift` | 4 | `WalyMessage` becomes `WalyReply` |
| `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift` | 4, 5, 6 | Wiring |
| `apps/mac/Tests/OrionTests/WalyControllerTests.swift` | 4, 5 | Controller tests with a fake listener |
| `apps/mac/Sources/Orion/Workspace/Waly/WalyVoice.swift` | 5 | Optional spoken replies |
| `apps/mac/Sources/Orion/Shelf/Settings/SettingsView.swift` | 5 | "Read Waly's replies aloud" toggle |
| `apps/mac/Sources/Orion/Workspace/Waly/CircleOverlay.swift` | 6 | Drag-to-circle trail |
| `apps/mac/Sources/Orion/Workspace/Waly/WalyCapture.swift` | 6 | Pane snapshot + "what's under it" |
| `apps/mac/Sources/Orion/Workspace/Panes/BrowserPane.swift` | 6 | Registers its capture |
| `docs/runbooks/orion-mac.md`, the spec | 7 | Manual checks, status |

## Parallel execution map

- Tasks **1** and **2** can run in parallel (no shared files).
- Task **3** needs Task 1 (`WalyState`).
- Task **4** needs 1, 2 and 3.
- Tasks **5** and **6** both edit `WorkspaceScreen` and `WalyController`: run them one after the other (5 then 6).
- Task **7** last.

---

### Task 1: Waly rules in OrionAppCore

**Files:**
- Create: `apps/mac/Sources/OrionAppCore/Waly/OptionTapDetector.swift`
- Create: `apps/mac/Sources/OrionAppCore/Waly/WalyState.swift`
- Create: `apps/mac/Sources/OrionAppCore/Waly/WalyReply.swift`
- Create: `apps/mac/Sources/OrionAppCore/Waly/WalyIntent.swift`
- Create: `apps/mac/Sources/OrionAppCore/Waly/WalyRequest.swift`
- Create: `apps/mac/Sources/OrionAppCore/Waly/WalyReplyTracker.swift`
- Test: `apps/mac/Tests/OrionAppCoreTests/WalyRulesTests.swift`

**Interfaces:**
- Consumes: `WorkspaceTool` (`OrionAppCore/Workspace/WorkspaceTool.swift`, `.available`, `.title`), `StreamMessage` and `StreamStar` (`OrionAppCore/Stream/StreamSnapshot.swift`; `StreamStar.Status` cases are `working, needs_you, stuck, done`). Their memberwise initialisers are internal, so tests use `@testable import OrionAppCore`.
- Produces (all `public`):
  - `struct OptionTapDetector` with `init()`, `mutating func flagsChanged(keyCode: UInt16, option: Bool, otherModifiers: Bool, at: TimeInterval) -> Bool` (true = a tap), `mutating func interrupt()`, `static let window: TimeInterval = 0.35`.
  - `enum WalyState: String, CaseIterable` cases `resting, summoned, listening, pointing, thinking, working, needsYou, didntCatch, done`; nested `enum Event` cases `tap, ready, dragBegan, dragEnded, cancel, nothingHeard, working, needsYou, done, stuck, timeout`; `func next(_ event: Event) -> WalyState?`; `var timeout: Duration?`; `var isListening: Bool`; `var isVisible: Bool`.
  - `struct WalyReply: Equatable, Sendable` with `enum Style { case bubble, pill }`, `let text: String`, `let style: Style`, `init(text:style:)`, `static func classify(_ text: String, status: StreamStar.Status?) -> WalyReply`, `static func pill(_ text: String) -> WalyReply`, `static let maxPillLength = 60`.
  - `enum WalyIntent` with `static func parse(_ utterance: String) -> (tool: WorkspaceTool?, rest: String)`.
  - `struct WalyCircle: Equatable, Sendable` with `let tool: WorkspaceTool`, `let detail: String?`, `init(tool:detail:)`; `enum WalyRequest` with `static func body(transcript: String, openTools: [WorkspaceTool], focused: WorkspaceTool?, docsName: String?, circles: [WalyCircle]) -> String`.
  - `struct WalyReplyTracker` with `init(knownMessageIDs: Set<String>)`, `enum Event: Equatable { case state(WalyState.Event), say(WalyReply) }`, `mutating func update(messages: [StreamMessage], stars: [StreamStar]) -> [Event]`.

- [ ] **Step 1: Write the failing tests**

Create `apps/mac/Tests/OrionAppCoreTests/WalyRulesTests.swift`:

```swift
import Foundation
import Testing
@testable import OrionAppCore

struct WalyRulesTests {
    // MARK: OptionTapDetector
    private let left: UInt16 = 58, right: UInt16 = 61, shift: UInt16 = 56

    @Test func quickLeftOrRightOptionIsATap() {
        for key in [left, right] {
            var d = OptionTapDetector()
            #expect(!d.flagsChanged(keyCode: key, option: true, otherModifiers: false, at: 10))
            #expect(d.flagsChanged(keyCode: key, option: false, otherModifiers: false, at: 10.2))
        }
    }

    @Test func heldOptionIsNotATap() {
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        #expect(!d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 10.5))
    }

    @Test func optionWithAKeyIsNotATap() { // ⌥E types é
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        d.interrupt()
        #expect(!d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 10.1))
    }

    @Test func optionWithAnotherModifierIsNotATap() {
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        _ = d.flagsChanged(keyCode: shift, option: true, otherModifiers: true, at: 10.05)
        _ = d.flagsChanged(keyCode: shift, option: true, otherModifiers: false, at: 10.1)
        #expect(!d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 10.15))
    }

    @Test func bothOptionKeysTogetherIsNotATap() {
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        _ = d.flagsChanged(keyCode: right, option: true, otherModifiers: false, at: 10.05)
        #expect(!d.flagsChanged(keyCode: right, option: true, otherModifiers: false, at: 10.1))
        #expect(!d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 10.15))
    }

    @Test func aTapAfterAFailedOneStillWorks() {
        var d = OptionTapDetector()
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 10)
        _ = d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 11)
        _ = d.flagsChanged(keyCode: left, option: true, otherModifiers: false, at: 12)
        #expect(d.flagsChanged(keyCode: left, option: false, otherModifiers: false, at: 12.1))
    }

    // MARK: WalyState
    @Test func summonListenSendHappyPath() {
        var s = WalyState.resting
        for (event, expected) in [(WalyState.Event.tap, WalyState.summoned), (.ready, .listening), (.dragBegan, .pointing),
                                  (.dragEnded, .listening), (.tap, .thinking), (.working, .working),
                                  (.needsYou, .needsYou), (.tap, .summoned)] {
            s = s.next(event) ?? s
            #expect(s == expected)
        }
    }

    @Test func illegalEventsAreIgnored() {
        #expect(WalyState.resting.next(.done) == nil)
        #expect(WalyState.thinking.next(.tap) == nil)
        #expect(WalyState.resting.next(.cancel) == nil)
    }

    @Test func cancelAndTimeouts() {
        #expect(WalyState.listening.next(.cancel) == .resting)
        #expect(WalyState.needsYou.next(.cancel) == .resting)
        #expect(WalyState.thinking.next(.nothingHeard) == .didntCatch)
        #expect(WalyState.thinking.next(.stuck) == .didntCatch)
        #expect(WalyState.done.timeout == .seconds(2))
        #expect(WalyState.didntCatch.timeout == .seconds(3))
        #expect(WalyState.listening.timeout == nil)
        #expect(WalyState.done.next(.timeout) == .resting)
        #expect(WalyState.summoned.next(.needsYou) == .needsYou) // permission refused
        #expect(WalyState.listening.isListening && WalyState.pointing.isListening && WalyState.summoned.isListening)
        #expect(!WalyState.resting.isVisible && WalyState.working.isVisible)
    }

    // MARK: WalyReply
    @Test func needsYouOrQuestionIsABubble() {
        #expect(WalyReply.classify("Shall I add a footer?", status: nil) == WalyReply(text: "Shall I add a footer?", style: .bubble))
        let long = "I made two versions. Which do you prefer, the dark one or the light one."
        #expect(WalyReply.classify(long, status: .needs_you) == WalyReply(text: long, style: .bubble))
    }

    @Test func plainMessagesBecomeShortPills() {
        #expect(WalyReply.classify("Done. I changed the hero and the footer.", status: .done) == WalyReply(text: "Done.", style: .pill))
        let long = String(repeating: "word ", count: 30)
        let pill = WalyReply.classify(long, status: nil)
        #expect(pill.style == .pill)
        #expect(pill.text.count == WalyReply.maxPillLength)
        #expect(pill.text.hasSuffix("…"))
        #expect(WalyReply.classify("   ", status: .done) == WalyReply(text: "Done", style: .pill))
    }

    // MARK: WalyIntent
    @Test func openIntents() {
        #expect(WalyIntent.parse("Open canvas") == (tool: .canvas, rest: ""))
        #expect(WalyIntent.parse("show the browser and go to apple.com") == (tool: .browser, rest: "go to apple.com"))
        #expect(WalyIntent.parse("New doc. Write a brief for the launch") == (tool: .docs, rest: "Write a brief for the launch"))
        #expect(WalyIntent.parse("open terminal") == (tool: nil, rest: "open terminal"))
        #expect(WalyIntent.parse("make the button bigger") == (tool: nil, rest: "make the button bigger"))
        #expect(WalyIntent.parse("opening canvases is fun") == (tool: nil, rest: "opening canvases is fun"))
    }

    // MARK: WalyRequest
    @Test func requestBodyCarriesContext() {
        let body = WalyRequest.body(transcript: "make this bigger", openTools: [.docs, .canvas], focused: .docs,
                                    docsName: "brief.pdf",
                                    circles: [WalyCircle(tool: .canvas, detail: nil), WalyCircle(tool: .browser, detail: "button “Sign up”")])
        #expect(body == "make this bigger\n\nWorkspace: Open panes: Docs (brief.pdf, focused), Canvas. Circled: Canvas; Browser button “Sign up”.")
        #expect(WalyRequest.body(transcript: "hi", openTools: [], focused: nil, docsName: nil, circles: []) == "hi")
    }

    // MARK: WalyReplyTracker
    private func message(_ id: String, orion: Bool, _ text: String = "x", replyTo: String? = nil) -> StreamMessage {
        StreamMessage(id: id, authorName: orion ? "Orion" : "Me", isOrion: orion, text: text, attachments: [],
                      createdAt: Date(timeIntervalSince1970: 0), replyToID: replyTo, delivery: "sent", taskID: nil)
    }
    private func star(_ source: String, _ status: StreamStar.Status) -> StreamStar {
        StreamStar(id: "s-\(source)", sourceMessageID: source, title: "t", status: status, constellation: nil,
                   createdAt: Date(timeIntervalSince1970: 0), followupMessageIDs: [])
    }

    @Test func trackerWaitsForTheRequestThenReportsWorking() {
        var t = WalyReplyTracker(knownMessageIDs: ["old"])
        #expect(t.update(messages: [message("old", orion: false)], stars: []).isEmpty)
        #expect(t.update(messages: [message("old", orion: false), message("me", orion: false)], stars: []) == [.state(.working)])
        #expect(t.update(messages: [message("old", orion: false), message("me", orion: false)], stars: [star("me", .working)]).isEmpty)
    }

    @Test func trackerTurnsAQuestionIntoNeedsYou() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [])
        let events = t.update(messages: [message("me", orion: false), message("a", orion: true, "Which colour?", replyTo: "me")],
                              stars: [star("me", .needs_you)])
        #expect(events == [.say(WalyReply(text: "Which colour?", style: .bubble)), .state(.needsYou)])
    }

    @Test func trackerFinishesWithAPillOnce() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [])
        let msgs = [message("me", orion: false), message("a", orion: true, "Done. Hero is bigger.")]
        #expect(t.update(messages: msgs, stars: [star("me", .done)]) == [.say(WalyReply(text: "Done.", style: .pill)), .state(.done)])
        #expect(t.update(messages: msgs, stars: [star("me", .done)]).isEmpty)
    }

    @Test func trackerKeepsWorkingAfterAnAcknowledgement() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [star("me", .working)])
        let events = t.update(messages: [message("me", orion: false), message("a", orion: true, "On it.")], stars: [star("me", .working)])
        #expect(events == [.say(WalyReply(text: "On it.", style: .pill))])
        let finished = t.update(messages: [message("me", orion: false), message("a", orion: true, "On it.")], stars: [star("me", .done)])
        #expect(finished == [.state(.done)])
    }

    @Test func trackerDoneWithoutAMessageSaysDone() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [star("me", .working)])
        #expect(t.update(messages: [message("me", orion: false)], stars: [star("me", .done)]) == [.say(.pill("Done")), .state(.done)])
    }

    @Test func trackerReportsStuck() {
        var t = WalyReplyTracker(knownMessageIDs: [])
        _ = t.update(messages: [message("me", orion: false)], stars: [star("me", .working)])
        #expect(t.update(messages: [message("me", orion: false)], stars: [star("me", .stuck)])
                == [.say(.pill("I got stuck. Tap ⌥ to tell me more")), .state(.stuck)])
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd apps/mac && swift test --filter WalyRulesTests`
Expected: compile errors (`cannot find 'OptionTapDetector' in scope`, etc.).

- [ ] **Step 3: Implement `OptionTapDetector`**

`apps/mac/Sources/OrionAppCore/Waly/OptionTapDetector.swift`:

```swift
import Foundation

/// Decides when ⌥ was tapped on its own: pressed and released within 350 ms with no
/// other key, click or modifier in between. Left (58) and right (61) ⌥ both count.
/// Feed it every flagsChanged event; call `interrupt()` on keyDown and mouseDown.
public struct OptionTapDetector: Sendable {
    public static let window: TimeInterval = 0.35
    private static let optionKeys: Set<UInt16> = [58, 61]

    private var pressed: (keyCode: UInt16, at: TimeInterval)?
    /// Set when a press stops being a clean tap; cleared once every ⌥ is released.
    private var spoiled = false

    public init() {}

    public mutating func flagsChanged(keyCode: UInt16, option: Bool, otherModifiers: Bool, at time: TimeInterval) -> Bool {
        guard Self.optionKeys.contains(keyCode) else {
            // Another modifier went down or up.
            spoil(stillHeld: option)
            return false
        }
        if otherModifiers { spoil(stillHeld: option); return false }
        if option {
            if let pressed, pressed.keyCode != keyCode { spoil(stillHeld: true); return false }
            if pressed == nil, !spoiled { pressed = (keyCode, time) }
            return false
        }
        // ⌥ released and no ⌥ left down.
        defer { pressed = nil; spoiled = false }
        guard !spoiled, let pressed, pressed.keyCode == keyCode else { return false }
        return time - pressed.at <= Self.window
    }

    public mutating func interrupt() { spoil(stillHeld: pressed != nil) }

    private mutating func spoil(stillHeld: Bool) {
        pressed = nil
        spoiled = stillHeld
    }
}
```

- [ ] **Step 4: Implement `WalyState`**

`apps/mac/Sources/OrionAppCore/Waly/WalyState.swift`:

```swift
/// Waly's nine states (spec table) and the only moves allowed between them.
public enum WalyState: String, CaseIterable, Sendable {
    case resting, summoned, listening, pointing, thinking, working, needsYou, didntCatch, done

    public enum Event: Equatable, Sendable {
        case tap, ready, dragBegan, dragEnded, cancel, nothingHeard, working, needsYou, done, stuck, timeout
    }

    /// The next state, or nil when the event doesn't apply (callers ignore it).
    public func next(_ event: Event) -> WalyState? {
        switch (self, event) {
        case (.resting, .tap), (.working, .tap), (.needsYou, .tap), (.didntCatch, .tap), (.done, .tap): .summoned
        case (.summoned, .ready), (.pointing, .dragEnded): .listening
        case (.summoned, .tap), (.listening, .tap), (.pointing, .tap): .thinking
        case (.listening, .dragBegan): .pointing
        case (.summoned, .cancel), (.listening, .cancel), (.pointing, .cancel), (.thinking, .cancel),
             (.working, .cancel), (.needsYou, .cancel), (.didntCatch, .cancel), (.done, .cancel),
             (.didntCatch, .timeout), (.done, .timeout): .resting
        case (.thinking, .working), (.needsYou, .working): .working
        case (.summoned, .needsYou), (.thinking, .needsYou), (.working, .needsYou): .needsYou
        case (.listening, .nothingHeard), (.thinking, .nothingHeard), (.thinking, .stuck), (.working, .stuck),
             (.needsYou, .stuck): .didntCatch
        case (.thinking, .done), (.working, .done), (.needsYou, .done): .done
        default: nil
        }
    }

    public var timeout: Duration? {
        switch self {
        case .done: .seconds(2)
        case .didntCatch: .seconds(3)
        default: nil
        }
    }

    /// Microphone open: the wand is your cursor.
    public var isListening: Bool { [.summoned, .listening, .pointing].contains(self) }
    public var isVisible: Bool { self != .resting }
}
```

- [ ] **Step 5: Implement `WalyReply`**

`apps/mac/Sources/OrionAppCore/Waly/WalyReply.swift`:

```swift
import Foundation

/// How Waly shows an agent message: a typing bubble for questions and needs-you,
/// a short fading pill for everything else.
public struct WalyReply: Equatable, Sendable {
    public enum Style: Equatable, Sendable { case bubble, pill }
    public static let maxPillLength = 60

    public let text: String
    public let style: Style

    public init(text: String, style: Style) {
        self.text = text
        self.style = style
    }

    public static func pill(_ text: String) -> WalyReply { WalyReply(text: text, style: .pill) }

    /// Star status first; "ends with ?" only as the fallback.
    public static func classify(_ text: String, status: StreamStar.Status?) -> WalyReply {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if status == .needs_you || trimmed.hasSuffix("?") { return WalyReply(text: trimmed, style: .bubble) }
        guard !trimmed.isEmpty else { return .pill("Done") }
        return .pill(shorten(firstSentence(trimmed)))
    }

    static func firstSentence(_ text: String) -> String {
        let line = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
        var previous: Character?
        for index in line.indices {
            let character = line[index]
            if let previous, ".!?".contains(previous), character == " " {
                return String(line[..<index])
            }
            previous = character
        }
        return line
    }

    static func shorten(_ text: String) -> String {
        guard text.count > maxPillLength else { return text }
        return String(text.prefix(maxPillLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
```

Note: `shorten` trims trailing spaces before adding "…", which can make the result shorter than 60. The test `pill.text.count == WalyReply.maxPillLength` uses a string of "word " repeated, whose 59th character is a letter (`"word word …"` positions: 59 = index 58, `58 % 5 == 3` → "d"), so no trimming happens there. Keep the trim.

- [ ] **Step 6: Implement `WalyIntent`**

`apps/mac/Sources/OrionAppCore/Waly/WalyIntent.swift`:

```swift
import Foundation

/// "Open canvas", "show the browser and …", "new doc. …": handled on the Mac so the
/// pane opens instantly. Anything after the intent is still sent to Waly.
public enum WalyIntent {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(?:open|show|new)\s+(?:(?:the|a|my)\s+)?(docs?|canvas|browser|terminal)\b[\s,.;:!]*(?:and\s+(?:then\s+)?)?"#,
        options: [.caseInsensitive]
    )

    public static func parse(_ utterance: String) -> (tool: WorkspaceTool?, rest: String) {
        let range = NSRange(utterance.startIndex..., in: utterance)
        guard let match = pattern.firstMatch(in: utterance, range: range),
              let nameRange = Range(match.range(at: 1), in: utterance),
              let whole = Range(match.range, in: utterance) else { return (nil, utterance) }
        let name = utterance[nameRange].lowercased()
        let tool: WorkspaceTool? = switch name {
        case "doc", "docs": .docs
        case "canvas": .canvas
        case "browser": .browser
        default: nil
        }
        guard let tool, WorkspaceTool.available.contains(tool) else { return (nil, utterance) }
        let rest = utterance[whole.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (tool, rest)
    }
}
```

Note: the test compares tuples with `==`; Swift supports `==` on tuples of up to six `Equatable` elements, and `WorkspaceTool?` is `Equatable`.

- [ ] **Step 7: Implement `WalyRequest`**

`apps/mac/Sources/OrionAppCore/Waly/WalyRequest.swift`:

```swift
/// Something the user circled while talking: which pane, and what was under it if known.
public struct WalyCircle: Equatable, Sendable {
    public let tool: WorkspaceTool
    public let detail: String?

    public init(tool: WorkspaceTool, detail: String?) {
        self.tool = tool
        self.detail = detail
    }
}

/// The message Waly sends: what you said, then one context line for the agent.
public enum WalyRequest {
    public static func body(transcript: String, openTools: [WorkspaceTool], focused: WorkspaceTool?,
                            docsName: String?, circles: [WalyCircle]) -> String {
        var parts: [String] = []
        if !openTools.isEmpty {
            let panes = openTools.map { tool -> String in
                var notes: [String] = []
                if tool == .docs, let docsName { notes.append(docsName) }
                if tool == focused { notes.append("focused") }
                return notes.isEmpty ? tool.title : "\(tool.title) (\(notes.joined(separator: ", ")))"
            }
            parts.append("Open panes: \(panes.joined(separator: ", ")).")
        }
        if !circles.isEmpty {
            let items = circles.map { circle in
                circle.detail.map { "\(circle.tool.title) \($0)" } ?? circle.tool.title
            }
            parts.append("Circled: \(items.joined(separator: "; ")).")
        }
        let spoken = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        return parts.isEmpty ? spoken : "\(spoken)\n\nWorkspace: \(parts.joined(separator: " "))"
    }
}
```

Add `import Foundation` at the top (for `trimmingCharacters`).

- [ ] **Step 8: Implement `WalyReplyTracker`**

`apps/mac/Sources/OrionAppCore/Waly/WalyReplyTracker.swift`:

```swift
/// Watches stream snapshots after Waly sends, and turns them into Waly events:
/// the request appearing (working), the agent's reply (bubble or pill), and the
/// request's Star status (working, needs you, stuck, done).
public struct WalyReplyTracker: Sendable {
    public enum Event: Equatable, Sendable {
        case state(WalyState.Event)
        case say(WalyReply)
    }

    private let known: Set<String>
    private var requestID: String?
    private var spoken: Set<String> = []
    private var lastStatus: StreamStar.Status?
    private var finished = false

    public init(knownMessageIDs: Set<String>) { known = knownMessageIDs }

    public mutating func update(messages: [StreamMessage], stars: [StreamStar]) -> [Event] {
        guard !finished else { return [] }
        var events: [Event] = []
        if requestID == nil {
            guard let request = messages.first(where: { !$0.isOrion && !known.contains($0.id) }) else { return [] }
            requestID = request.id
            events.append(.state(.working))
        }
        guard let requestID, let requestIndex = messages.firstIndex(where: { $0.id == requestID }) else { return events }
        let star = stars.first { $0.sourceMessageID == requestID }
        let status = star?.status
        let statusChanged = status != lastStatus
        lastStatus = status

        let replies = messages[messages.index(after: requestIndex)...].filter {
            $0.isOrion && !known.contains($0.id) && !spoken.contains($0.id)
        }
        if let reply = replies.last {
            spoken.formUnion(replies.map(\.id))
            let shown = WalyReply.classify(reply.text, status: status)
            events.append(.say(shown))
            if shown.style == .bubble {
                events.append(.state(.needsYou))
                return events
            }
            if status != .working, status != .stuck {
                finished = true
                events.append(.state(.done))
                return events
            }
        }
        guard statusChanged, let status else { return events }
        switch status {
        case .working:
            if !events.contains(.state(.working)) { events.append(.state(.working)) }
        case .stuck:
            finished = true
            events += [.say(.pill("I got stuck. Tap ⌥ to tell me more")), .state(.stuck)]
        case .done:
            finished = true
            if spoken.isEmpty { events.append(.say(.pill("Done"))) }
            events.append(.state(.done))
        case .needs_you:
            break // Waits for the agent's question to arrive as a message.
        }
        return events
    }
}
```

Check against the tests before running:
- `trackerWaitsForTheRequestThenReportsWorking`: third call: status changes nil → working; events already empty, so `.state(.working)` would be appended. The test expects empty. Fix: only emit the status-driven `.working` when the tracker hasn't already reported working. Add `private var reportedWorking = false`, set it to true wherever `.state(.working)` is appended, and guard the `.working` case with `if !reportedWorking`.
- `trackerKeepsWorkingAfterAnAcknowledgement`: first call reports `.state(.working)` (request found) and sets `reportedWorking`; status working is also recorded. Second call: reply "On it." with status working → `.say(pill)` only. Third call: status working → done, no new replies, `spoken` not empty → `[.state(.done)]`. ✔
- `trackerDoneWithoutAMessageSaysDone` and `trackerReportsStuck` follow the same path. ✔

Write the final file with `reportedWorking` included.

- [ ] **Step 9: Run the tests to verify they pass**

Run: `cd apps/mac && swift test --filter WalyRulesTests`
Expected: all `WalyRulesTests` pass. Then run `swift test` and confirm the whole suite still passes.

- [ ] **Step 10: Commit**

```bash
git add apps/mac/Sources/OrionAppCore/Waly apps/mac/Tests/OrionAppCoreTests/WalyRulesTests.swift
git commit -m "Waly rules: option tap, nine states, replies, intents, request text"
```

---

### Task 2: Waly's ears (on-device speech) and permissions

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/Waly/WalyListener.swift`
- Modify: `apps/mac/AppBundle/Info.plist` (add two keys before `NSAppTransportSecurity`)
- Modify: `apps/mac/AppBundle/Orion.entitlements` (add audio-input)

**Interfaces:**
- Consumes: nothing from other tasks.
- Produces:
  - `@MainActor protocol WalyListening: AnyObject` with `var transcript: String { get }`, `var level: Float { get }` (0…1), `var isPreparing: Bool { get }`, `func start() async throws(WalyListenerFailure)`, `func stop() async -> String`, `func cancel()`.
  - `enum WalyListenerFailure: Error, Equatable { case microphoneDenied, speechDenied, unsupportedLanguage, audio(String) }` with `var message: String` (the exact bubble copy from Global Constraints; `.audio` uses `"I couldn't open the microphone. Tap ⌥ to try again"`).
  - `@MainActor @Observable final class WalyListener: WalyListening`.

- [ ] **Step 1: Add the permission strings and entitlement**

In `apps/mac/AppBundle/Info.plist`, before `<key>NSAppTransportSecurity</key>`:

```xml
    <key>NSMicrophoneUsageDescription</key>
    <string>Waly listens only between your two ⌥ taps, so you can talk instead of type.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Waly turns what you say into text on this Mac.</string>
```

In `apps/mac/AppBundle/Orion.entitlements`, inside `<dict>`:

```xml
    <key>com.apple.security.device.audio-input</key>
    <true/>
```

Run: `plutil -lint apps/mac/AppBundle/Info.plist apps/mac/AppBundle/Orion.entitlements`
Expected: both `OK`.

- [ ] **Step 2: Write `WalyListener`**

`apps/mac/Sources/Orion/Workspace/Waly/WalyListener.swift`:

```swift
import AVFAudio
import AVFoundation
import Foundation
import Observation
import Speech

enum WalyListenerFailure: Error, Equatable {
    case microphoneDenied, speechDenied, unsupportedLanguage, audio(String)

    var message: String {
        switch self {
        case .microphoneDenied: "I can't hear you yet. Turn on the microphone for Orion in System Settings → Privacy & Security → Microphone."
        case .speechDenied: "I can't understand speech yet. Turn on Speech Recognition for Orion in System Settings → Privacy & Security."
        case .unsupportedLanguage: "I can't understand this Mac's language yet."
        case .audio: "I couldn't open the microphone. Tap ⌥ to try again"
        }
    }
}

@MainActor
protocol WalyListening: AnyObject {
    var transcript: String { get }
    var level: Float { get }
    var isPreparing: Bool { get }
    func start() async throws(WalyListenerFailure)
    func stop() async -> String
    func cancel()
}

/// Waly's ears: the microphone fed into Apple's on-device SpeechAnalyzer.
/// Volatile results give live text; stop() finalises and returns the whole transcript.
@MainActor @Observable
final class WalyListener: WalyListening {
    private(set) var transcript = ""
    private(set) var level: Float = 0
    private(set) var isPreparing = false

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var input: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var results: Task<Void, Never>?
    @ObservationIgnored private var finalized = ""

    func start() async throws(WalyListenerFailure) {
        cancel()
        transcript = ""
        finalized = ""
        level = 0
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw .microphoneDenied }
        guard await Self.speechAuthorized() else { throw .speechDenied }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { throw .unsupportedLanguage }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults], attributeOptions: [])
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                isPreparing = true
                defer { isPreparing = false }
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw WalyListenerFailure.audio("No audio format")
            }
            let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            try await analyzer.start(inputSequence: stream)
            results = Task { [weak self] in
                do {
                    for try await result in transcriber.results {
                        let text = String(result.text.characters)
                        guard let self else { return }
                        if result.isFinal {
                            self.finalized += text
                            self.transcript = self.finalized
                        } else {
                            self.transcript = self.finalized + text
                        }
                    }
                } catch {
                    // Cancelled or finished; the transcript so far stands.
                }
            }
            let engine = AVAudioEngine()
            let node = engine.inputNode
            let feed = WalyAudioFeed(from: node.outputFormat(forBus: 0), to: format, continuation: continuation) { [weak self] level in
                Task { @MainActor in self?.level = level }
            }
            node.installTap(onBus: 0, bufferSize: 4096, format: node.outputFormat(forBus: 0)) { buffer, _ in
                feed.push(buffer)
            }
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.analyzer = analyzer
            self.input = continuation
        } catch let failure as WalyListenerFailure {
            cancel()
            throw failure
        } catch {
            cancel()
            throw .audio(error.localizedDescription)
        }
    }

    func stop() async -> String {
        stopAudio()
        input?.finish()
        input = nil
        if let analyzer { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        await results?.value
        analyzer = nil
        results = nil
        level = 0
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        stopAudio()
        input?.finish()
        input = nil
        results?.cancel()
        results = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        level = 0
    }

    private func stopAudio() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private static func speechAuthorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
}

/// Runs on the audio thread: converts microphone buffers to the analyzer's format,
/// passes them on, and reports a 0…1 loudness for the star's glow.
private final class WalyAudioFeed: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let report: @Sendable (Float) -> Void

    init(from source: AVAudioFormat, to format: AVAudioFormat,
         continuation: AsyncStream<AnalyzerInput>.Continuation, report: @escaping @Sendable (Float) -> Void) {
        converter = source == format ? nil : AVAudioConverter(from: source, to: format)
        self.format = format
        self.continuation = continuation
        self.report = report
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        report(Self.level(buffer))
        guard let converter else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, output.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: output)) }
    }

    /// Root-mean-square of the first channel, mapped so normal speech sits around 0.5.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        return min(1, rms * 8)
    }
}
```

If the compiler rejects a concurrency detail (for example, `transcriber` or the tap closure crossing isolation), fix it with the smallest change: capture values into `let`s, mark the closure `@Sendable`, or move the work into `WalyAudioFeed`. Do not add `nonisolated(unsafe)` to `WalyListener` properties. If `AVCaptureDevice.requestAccess(for:)` is not available as `async` in this SDK, wrap the completion-handler form in `withCheckedContinuation`.

- [ ] **Step 3: Build**

Run: `cd apps/mac && swift build`
Expected: `Build complete!` with no new warnings in `WalyListener.swift`.

- [ ] **Step 4: Prove the ears work once (manual, 2 minutes)**

Temporarily add to the end of `WorkspaceScreen.content(_:project:)` modifiers (do not commit this):

```swift
.task { let l = WalyListener(); do { try await l.start(); try? await Task.sleep(for: .seconds(4)); print("WALY HEARD:", await l.stop()) } catch { print("WALY FAILED:", error) } }
```

Launch with `apps/mac/scripts/preview.sh` (see `docs/runbooks/orion-mac.md`), open a project, allow the two prompts, say "hello Waly" within four seconds, and check the terminal prints `WALY HEARD: Hello Waly` (any casing). Remove the line again. If you can't run the app (no display), say so in your report instead of claiming it worked.

- [ ] **Step 5: Commit**

```bash
git add apps/mac/Sources/Orion/Workspace/Waly/WalyListener.swift apps/mac/AppBundle/Info.plist apps/mac/AppBundle/Orion.entitlements
git commit -m "Waly hears you: on-device speech and microphone permission"
```

---

### Task 3: Waly's look: the nine states and the wand cursor

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/Waly/WalyFigure.swift`
- Create: `apps/mac/Sources/Orion/Workspace/Waly/WalyCursor.swift`
- Modify: `packages/orion-design-system/Sources/OrionDesignSystem/Components/OrionHatMark.swift` (make two helpers public)

**Interfaces:**
- Consumes: `WalyState` (Task 1); `WorkspaceArt.image(.wand)` (`Workspace/WorkspaceArt.swift`, a 32×74 SVG, star at the top right, handle at the bottom left); `OrionHatMark.workingSwayTransform(skewRadians:height:)` and `OrionHatMark.hopPose(_:)`.
- Produces:
  - `struct WalyFigure: View` with `init(state: WalyState, level: Float)`. Size: `OrionSpacing.lg` wide × `OrionSpacing.xxl` tall (the current `WalyLayer` wand size). Draws nothing for `.resting`.
  - `enum WalyCursor` with `@MainActor static func push()`, `@MainActor static func pop()` (balanced; extra pops are ignored).

- [ ] **Step 1: Make the hat helpers public**

In `OrionHatMark.swift` change:
- `nonisolated static func workingSwayTransform(` → `public nonisolated static func workingSwayTransform(`
- `static func hopPose(_ p: Double)` → `public nonisolated static func hopPose(_ p: Double)`

Run: `cd packages/orion-design-system && swift test`
Expected: all pass.

- [ ] **Step 2: Write `WalyFigure`**

`apps/mac/Sources/Orion/Workspace/Waly/WalyFigure.swift`:

```swift
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The wand in each of Waly's states. Same motion language as the hats:
/// working sways, needs-you hops. Reduce Motion draws it still.
struct WalyFigure: View {
    let state: WalyState
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var appeared = Date.now

    var body: some View {
        if state.isVisible, let wand = WorkspaceArt.image(.wand) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSince(appeared)
                pose(Image(nsImage: wand).resizable().interpolation(.none).scaledToFit(), at: t)
            }
            .frame(width: OrionSpacing.lg, height: OrionSpacing.xxl)
            .onChange(of: state, initial: true) { _, _ in appeared = .now }
            .accessibilityElement()
            .accessibilityLabel(Self.label(state))
        }
    }

    @ViewBuilder private func pose(_ wand: some View, at t: TimeInterval) -> some View {
        let blue = OrionColorRole.focus.resolve(in: scheme)
        let still = reduceMotion
        switch state {
        case .resting:
            EmptyView()
        case .summoned:
            let pop = still ? 1 : min(1, 0.6 + t / 0.18 * 0.4)
            wand.scaleEffect(pop, anchor: .bottom).overlay(alignment: .topTrailing) { sparkle(t, color: blue) }
        case .listening, .pointing:
            wand.background(alignment: .topTrailing) { glow(blue, strength: Double(level)) }
        case .thinking:
            wand.rotationEffect(.degrees(still ? 0 : (t / 0.6).truncatingRemainder(dividingBy: 1) * 360))
        case .working:
            let phase = still ? 0.25 : (t / 2.8).truncatingRemainder(dividingBy: 1)
            let skew = still ? 0 : (5 - 11 * (0.5 - 0.5 * cos(phase * 2 * .pi))) * .pi / 180
            GeometryReader { geo in
                wand.frame(width: geo.size.width, height: geo.size.height)
                    .transformEffect(OrionHatMark.workingSwayTransform(skewRadians: skew, height: geo.size.height))
            }
            .background(alignment: .topTrailing) { glow(blue, strength: 0.35) }
        case .needsYou:
            let (lift, sx, sy) = still ? (0, 1, 1) : OrionHatMark.hopPose((t / 1.6).truncatingRemainder(dividingBy: 1))
            wand.scaleEffect(x: sx, y: sy, anchor: .bottom).offset(y: -lift)
        case .didntCatch:
            let shake = still || t > 0.45 ? 0 : sin(t * 2 * .pi / 0.15) * 4
            wand.offset(x: shake).opacity(0.5)
        case .done:
            wand.overlay(alignment: .topTrailing) { burst(t, color: blue) }
        }
    }

    /// A soft square glow behind the star; brighter as you speak louder.
    private func glow(_ color: Color, strength: Double) -> some View {
        Rectangle()
            .fill(color.opacity(0.25 + 0.6 * min(1, max(0, strength))))
            .frame(width: OrionSpacing.md, height: OrionSpacing.md)
            .blur(radius: 6)
            .offset(x: 2, y: 2)
    }

    /// Four pixels flying out from the star when summoned (first 0.4 s).
    private func sparkle(_ t: TimeInterval, color: Color) -> some View {
        pixels(count: 4, t: t, duration: 0.4, distance: 12, color: color)
    }

    /// Eight pixels in a ring when done (first 0.6 s).
    private func burst(_ t: TimeInterval, color: Color) -> some View {
        pixels(count: 8, t: t, duration: 0.6, distance: 18, color: color)
    }

    private func pixels(count: Int, t: TimeInterval, duration: TimeInterval, distance: CGFloat, color: Color) -> some View {
        let p = reduceMotion ? 1 : min(1, t / duration)
        return ZStack {
            ForEach(0..<count, id: \.self) { index in
                let angle = Double(index) / Double(count) * 2 * .pi
                Rectangle().fill(color)
                    .frame(width: 3, height: 3)
                    .offset(x: cos(angle) * distance * p, y: sin(angle) * distance * p)
                    .opacity(reduceMotion ? 0 : 1 - p)
            }
        }
        .frame(width: OrionSpacing.md, height: OrionSpacing.md)
        .allowsHitTesting(false)
    }

    static func label(_ state: WalyState) -> String {
        switch state {
        case .resting: ""
        case .summoned, .listening: "Waly is listening"
        case .pointing: "Waly sees what you're circling"
        case .thinking: "Waly is thinking"
        case .working: "Waly is working"
        case .needsYou: "Waly needs you"
        case .didntCatch: "Waly didn't catch that"
        case .done: "Waly is done"
        }
    }
}
```

`appeared` resets whenever the state changes, so one-shot motions (summon pop, sparkle, shake, burst) play from the start of each state.

- [ ] **Step 3: Write `WalyCursor`**

`apps/mac/Sources/Orion/Workspace/Waly/WalyCursor.swift`:

```swift
import AppKit

/// While Waly listens, your arrow becomes the wand: the art mirrored so the star
/// sits top-left like an arrow tip, with the hot spot on the star.
enum WalyCursor {
    @MainActor private static var pushed = false
    @MainActor private static var cursor: NSCursor?

    @MainActor static func push() {
        guard !pushed, let cursor = make() else { return }
        cursor.push()
        pushed = true
    }

    @MainActor static func pop() {
        guard pushed else { return }
        NSCursor.pop()
        pushed = false
    }

    /// 16×37 pt: half the 32×74 art, crisp on Retina.
    @MainActor private static func make() -> NSCursor? {
        if let cursor { return cursor }
        guard let wand = WorkspaceArt.image(.wand) else { return nil }
        let size = NSSize(width: 16, height: 37)
        let mirrored = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .none
            let transform = NSAffineTransform()
            transform.translateX(by: rect.width, yBy: 0)
            transform.scaleX(by: -1, yBy: 1)
            transform.concat()
            wand.draw(in: rect)
            return true
        }
        // The star's centre in the mirrored art, measured from the top-left.
        let made = NSCursor(image: mirrored, hotSpot: NSPoint(x: 4, y: 6))
        cursor = made
        return made
    }
}
```

- [ ] **Step 4: Build and look at it**

Run: `cd apps/mac && swift build` → `Build complete!`.

Add a temporary SwiftUI preview at the bottom of `WalyFigure.swift` (keep it; previews are fine to commit):

```swift
#Preview("Waly states") {
    HStack(spacing: OrionSpacing.lg) {
        ForEach(WalyState.allCases.filter(\.isVisible), id: \.self) { state in
            VStack { WalyFigure(state: state, level: 0.6); Text(state.rawValue).font(.caption) }
        }
    }
    .padding(OrionSpacing.xl)
}
```

If you can render previews, check: the summon pops, working sways, needs-you hops, didn't-catch shakes and dims. If the cursor hot spot looks off when Task 4 wires it, adjust `hotSpot` only.

- [ ] **Step 5: Commit**

```bash
git add apps/mac/Sources/Orion/Workspace/Waly/WalyFigure.swift apps/mac/Sources/Orion/Workspace/Waly/WalyCursor.swift packages/orion-design-system/Sources/OrionDesignSystem/Components/OrionHatMark.swift
git commit -m "Waly's nine states and the wand cursor"
```

---

### Task 4: The summon loop (tap, talk, tap to send, esc to cancel)

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift`
- Create: `apps/mac/Sources/Orion/Workspace/Waly/WalySpeech.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/WalyLayer.swift` (rewrite)
- Modify: `apps/mac/Sources/Orion/Workspace/WorkspaceModel.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift`
- Modify: `apps/mac/Tests/OrionTests/WorkspaceModelTests.swift` (only if the `WalyMessage` change breaks it)
- Test: `apps/mac/Tests/OrionTests/WalyControllerTests.swift`

**Interfaces:**
- Consumes: Task 1 (`OptionTapDetector`, `WalyState`, `WalyReply`), Task 2 (`WalyListening`, `WalyListener`, `WalyListenerFailure`), Task 3 (`WalyFigure`, `WalyCursor`).
- Produces:
  - `@MainActor @Observable final class WalyController` with:
    - `init(listener: any WalyListening = WalyListener(), cursor: @escaping @MainActor (Bool) -> Void = { $0 ? WalyCursor.push() : WalyCursor.pop() })`
    - `private(set) var state: WalyState`, `private(set) var reply: WalyReply?`, `var anchor: CGPoint` (where the figure stands, workspace coordinates), `var pointer: CGPoint` (mouse, workspace coordinates)
    - `var listener: any WalyListening { get }`
    - `var onSend: (@MainActor (String) async -> Void)?`
    - `var pendingQuestion: WalyReply?` (set by drop; shown on the next summon)
    - `func tap()`, `func cancel()`, `func apply(_ event: WalyState.Event)`, `func say(_ reply: WalyReply)`
  - `typealias WalyMessage = WalyReply` in `WorkspaceModel.swift` (keeps existing code and tests compiling).
  - `struct WalyLayer: View` with `init(controller: WalyController, bounds: CGSize)`.
  - `struct WalyInputObserver: NSViewRepresentable` with `init(tap: @escaping () -> Void, pointer: @escaping (CGPoint) -> Void)`.

- [ ] **Step 1: Write the failing controller tests**

`apps/mac/Tests/OrionTests/WalyControllerTests.swift`:

```swift
import Foundation
import Testing
import OrionAppCore
@testable import Orion

@MainActor
final class FakeListener: WalyListening {
    var transcript = ""
    var level: Float = 0
    var isPreparing = false
    var failure: WalyListenerFailure?
    var heard = ""
    var started = 0, stopped = 0, cancelled = 0

    func start() async throws(WalyListenerFailure) {
        started += 1
        if let failure { throw failure }
    }
    func stop() async -> String { stopped += 1; return heard }
    func cancel() { cancelled += 1 }
}

@MainActor
struct WalyControllerTests {
    private func make() -> (WalyController, FakeListener, CursorLog) {
        let listener = FakeListener()
        let log = CursorLog()
        let controller = WalyController(listener: listener, cursor: { log.events.append($0) })
        return (controller, listener, log)
    }

    @Test func tapListensThenTapSends() async {
        let (waly, listener, cursor) = make()
        var sent: [String] = []
        waly.onSend = { sent.append($0) }
        waly.tap()
        await waly.settle()
        #expect(waly.state == .listening)
        #expect(listener.started == 1)
        #expect(cursor.events == [true])
        listener.heard = "make the hero bigger"
        waly.tap()
        await waly.settle()
        #expect(sent == ["make the hero bigger"])
        #expect(waly.state == .thinking)
        #expect(cursor.events == [true, false])
    }

    @Test func silenceIsDidntCatchThat() async {
        let (waly, listener, _) = make()
        waly.tap(); await waly.settle()
        listener.heard = ""
        waly.tap(); await waly.settle()
        #expect(waly.state == .didntCatch)
        #expect(waly.reply == .pill("Didn't catch that. Tap ⌥ and try again"))
    }

    @Test func escCancelsListening() async {
        let (waly, listener, cursor) = make()
        waly.tap(); await waly.settle()
        waly.cancel()
        #expect(waly.state == .resting)
        #expect(listener.cancelled >= 1)
        #expect(cursor.events == [true, false])
    }

    @Test func refusedMicrophoneExplainsInABubble() async {
        let (waly, listener, cursor) = make()
        listener.failure = .microphoneDenied
        waly.tap(); await waly.settle()
        #expect(waly.state == .needsYou)
        #expect(waly.reply == WalyReply(text: WalyListenerFailure.microphoneDenied.message, style: .bubble))
        #expect(cursor.events == [true, false])
    }

    @Test func aDroppedQuestionShowsOnSummon() async {
        let (waly, _, _) = make()
        waly.pendingQuestion = WalyReply(text: "What do you want me to do with brief.pdf?", style: .bubble)
        waly.tap(); await waly.settle()
        #expect(waly.reply?.text == "What do you want me to do with brief.pdf?")
        #expect(waly.pendingQuestion == nil)
    }

    @Test func tappingAgainClearsTheBubble() async {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap) // summoned → thinking
        waly.say(WalyReply(text: "Which one?", style: .bubble))
        waly.apply(.needsYou)
        waly.tap(); await waly.settle()
        #expect(waly.state == .listening)
        #expect(waly.reply == nil)
    }
}

@MainActor final class CursorLog { var events: [Bool] = [] }
```

`settle()` is a test helper on the controller (Step 3) that awaits the in-flight start/stop task.

Run: `cd apps/mac && swift test --filter WalyControllerTests`
Expected: compile failure (`cannot find 'WalyController'`).

- [ ] **Step 2: `WalyMessage` becomes `WalyReply`**

In `WorkspaceModel.swift` delete the `struct WalyMessage { … }` block and add `typealias WalyMessage = WalyReply` (it already imports `OrionAppCore`). `WalyReply(text:style:)` and `.bubble` match the old spelling, so `WorkspaceModel.receive` and `WorkspaceModelTests` compile unchanged.

- [ ] **Step 3: Write `WalyController`**

`apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift`:

```swift
import Foundation
import Observation
import OrionAppCore

/// One workspace's Waly: summon → listen → send → reply, with timers for the
/// states that end on their own and for pills that fade.
@MainActor @Observable
final class WalyController {
    private(set) var state: WalyState = .resting
    private(set) var reply: WalyReply?
    var anchor: CGPoint = .zero
    var pointer: CGPoint = .zero
    var pendingQuestion: WalyReply?
    @ObservationIgnored var onSend: (@MainActor (String) async -> Void)?

    let listener: any WalyListening
    @ObservationIgnored private let cursor: @MainActor (Bool) -> Void
    @ObservationIgnored private var cursorShown = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var stateTimer: Task<Void, Never>?
    @ObservationIgnored private var replyTimer: Task<Void, Never>?

    static let pillLifetime: Duration = .seconds(4)

    init(listener: any WalyListening = WalyListener(),
         cursor: @escaping @MainActor (Bool) -> Void = { $0 ? WalyCursor.push() : WalyCursor.pop() }) {
        self.listener = listener
        self.cursor = cursor
    }

    /// ⌥ was tapped.
    func tap() {
        if state.isListening { send() } else if state.next(.tap) != nil { summon() }
    }

    /// esc: stop listening, or dismiss what Waly is showing.
    func cancel() {
        guard state.next(.cancel) != nil else { return }
        work?.cancel()
        if state.isListening { listener.cancel() }
        showCursor(false)
        reply = nil
        apply(.cancel)
    }

    func apply(_ event: WalyState.Event) {
        guard let next = state.next(event) else { return }
        state = next
        stateTimer?.cancel()
        if next == .resting, reply?.style == .bubble { reply = nil }
        if let timeout = next.timeout {
            stateTimer = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled, let self, self.state == next else { return }
                self.apply(.timeout)
            }
        }
    }

    func say(_ reply: WalyReply) {
        self.reply = reply
        replyTimer?.cancel()
        guard reply.style == .pill else { return }
        replyTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.pillLifetime)
            guard !Task.isCancelled, let self, self.reply == reply else { return }
            self.reply = nil
        }
    }

    /// Tests: wait for the current start or stop to finish.
    func settle() async { await work?.value }

    private func summon() {
        apply(.tap)
        anchor = pointer
        if let pendingQuestion {
            say(pendingQuestion)
            self.pendingQuestion = nil
        } else {
            reply = nil
        }
        showCursor(true)
        work = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.listener.start()
                guard !Task.isCancelled, self.state == .summoned else { return }
                self.apply(.ready)
            } catch {
                guard !Task.isCancelled else { return }
                self.showCursor(false)
                self.say(WalyReply(text: error.message, style: .bubble))
                self.apply(.needsYou)
            }
        }
    }

    private func send() {
        let previous = work
        apply(.tap) // → thinking
        anchor = pointer
        showCursor(false)
        if reply?.style == .bubble { reply = nil }
        work = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            let text = await self.listener.stop()
            guard !Task.isCancelled, self.state == .thinking else { return }
            guard !text.isEmpty else {
                self.say(.pill("Didn't catch that. Tap ⌥ and try again"))
                self.apply(.nothingHeard)
                return
            }
            await self.onSend?(text)
        }
    }

    private func showCursor(_ shown: Bool) {
        guard shown != cursorShown else { return }
        cursorShown = shown
        cursor(shown)
    }
}
```

Notes for the implementer:
- In `summon`, `try await self.listener.start()` uses typed throws, so `error` is a `WalyListenerFailure` and `error.message` compiles.
- In the test `tappingAgainClearsTheBubble`, the controller starts in `.thinking` without a running listener; `tap()` from `.needsYou` goes through `summon()`, which clears `reply` because there is no pending question. ✔
- In `send`, awaiting `previous` makes a very fast second tap (before `start()` returns) wait for the microphone to open, then stop it cleanly.

- [ ] **Step 4: Run the controller tests**

Run: `cd apps/mac && swift test --filter WalyControllerTests`
Expected: all pass.

- [ ] **Step 5: Write the speech views**

`apps/mac/Sources/Orion/Workspace/Waly/WalySpeech.swift`:

```swift
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Waly's pixel speech bubble: types itself out (~40 characters a second), no buttons.
struct WalyBubble: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    var body: some View {
        Text(String(text.prefix(reduceMotion ? text.count : shown)))
            .font(OrionFont.ui(size: 13))
            .foregroundStyle(OrionColor.black.color)
            .padding(OrionSpacing.sm)
            .frame(width: 240, alignment: .leading)
            .background(OrionColor.offWhite.color, in: PixelCorners())
            .accessibilityLabel(text)
            .task(id: text) {
                shown = 0
                while shown < text.count, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(25))
                    shown += 1
                }
            }
    }
}

/// A quick note ("Done", "On it.") or the live transcript: one line, fades away.
struct WalyPill: View {
    let text: String
    var isLive = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(OrionFont.ui(size: 12, weight: isLive ? .regular : .semibold))
            .lineLimit(isLive ? 3 : 1)
            .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            .padding(.horizontal, OrionSpacing.sm).padding(.vertical, OrionSpacing.xs)
            .frame(maxWidth: 280, alignment: .leading)
            .background(WorkspaceChrome.surface(in: scheme, tint: 0.22), in: Capsule())
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Square corners with a one-pixel-step notch, matching the pixel art.
struct PixelCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let notch = min(6, rect.width / 2, rect.height / 2)
        let x = rect.minX, y = rect.minY, right = rect.maxX, bottom = rect.maxY
        var path = Path()
        path.addLines([
            CGPoint(x: x + notch, y: y), CGPoint(x: right - notch, y: y),
            CGPoint(x: right - notch, y: y + notch), CGPoint(x: right, y: y + notch),
            CGPoint(x: right, y: bottom - notch), CGPoint(x: right - notch, y: bottom - notch),
            CGPoint(x: right - notch, y: bottom), CGPoint(x: x + notch, y: bottom),
            CGPoint(x: x + notch, y: bottom - notch), CGPoint(x: x, y: bottom - notch),
            CGPoint(x: x, y: y + notch), CGPoint(x: x + notch, y: y + notch),
        ])
        path.closeSubpath()
        return path
    }
}
```

Check `WorkspaceChrome.surface(in:tint:)` exists with that signature (`Workspace/WorkspaceChrome.swift`; `WorkspaceScreen` already calls it). `PixelCorners` moves here from `WalyLayer.swift`; delete the old copy in Step 6.

- [ ] **Step 6: Rewrite `WalyLayer.swift`**

Replace the whole file with:

```swift
import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Waly on the workspace: the live transcript beside your wand cursor while it
/// listens; afterwards the figure stands where you sent from, with its bubble or pill.
struct WalyLayer: View {
    let controller: WalyController
    let bounds: CGSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            if controller.state.isListening {
                let live = controller.listener.isPreparing ? "Getting Waly's ears ready…" : controller.listener.transcript
                VStack(alignment: .leading, spacing: OrionSpacing.xs) {
                    if let reply = controller.reply, reply.style == .bubble { WalyBubble(text: reply.text) }
                    if !live.isEmpty { WalyPill(text: live, isLive: true) }
                }
                .offset(x: clampX(controller.pointer.x + 30, width: 280), y: controller.pointer.y + 26)
            } else if controller.state.isVisible || controller.reply != nil {
                HStack(alignment: .top, spacing: OrionSpacing.xs) {
                    WalyFigure(state: controller.state, level: controller.listener.level)
                    if let reply = controller.reply {
                        if reply.style == .bubble { WalyBubble(text: reply.text) } else { WalyPill(text: reply.text) }
                    }
                }
                .offset(x: clampX(controller.anchor.x, width: 300), y: clampY(controller.anchor.y))
                .transition(.opacity)
            }
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
        .animation(.snappy(duration: OrionMotion.standard), value: controller.state)
        .allowsHitTesting(false)
    }

    private func clampX(_ x: CGFloat, width: CGFloat) -> CGFloat { min(max(OrionSpacing.sm, x), max(OrionSpacing.sm, bounds.width - width)) }
    private func clampY(_ y: CGFloat) -> CGFloat { min(max(OrionSpacing.sm, y - OrionSpacing.xxl), max(OrionSpacing.sm, bounds.height - 140)) }
}

/// Watches ⌥ taps and the mouse inside the workspace window without consuming events.
struct WalyInputObserver: NSViewRepresentable {
    let tap: () -> Void
    let pointer: (CGPoint) -> Void

    func makeNSView(context: Context) -> ObserverView { ObserverView() }
    func updateNSView(_ view: ObserverView, context: Context) {
        view.tap = tap
        view.pointer = pointer
    }
    static func dismantleNSView(_ view: ObserverView, coordinator: ()) { view.stop() }

    final class ObserverView: NSView {
        var tap: (() -> Void)?
        var pointer: ((CGPoint) -> Void)?
        private var monitor: Any?
        private var detector = OptionTapDetector()

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            window.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged]
            ) { [weak self] event in
                self?.observe(event)
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            detector = OptionTapDetector()
        }

        private func observe(_ event: NSEvent) {
            guard event.window === window, window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor else {
                detector.interrupt()
                return
            }
            switch event.type {
            case .flagsChanged:
                let flags = event.modifierFlags
                let others = !flags.intersection([.control, .shift, .command, .function]).isEmpty
                if detector.flagsChanged(keyCode: event.keyCode, option: flags.contains(.option),
                                         otherModifiers: others, at: event.timestamp) {
                    tap?()
                }
            case .mouseMoved, .leftMouseDragged:
                pointer?(convert(event.locationInWindow, from: nil))
            default:
                detector.interrupt()
                if event.type == .leftMouseDown || event.type == .rightMouseDown {
                    pointer?(convert(event.locationInWindow, from: nil))
                }
            }
        }
    }
}
```

The observer view is placed in the workspace root's `.background`, so its bounds equal the root's and the converted point is in the same space as `WorkspaceToolDrag.coordinateSpace`. (`isFlipped` makes y grow downwards like SwiftUI.)

- [ ] **Step 7: Wire it into `WorkspaceScreen`**

In `WorkspaceScreen.swift`:

1. Replace `@State private var summonID: UUID?` with `@State private var waly = WalyController()` and add `@State private var surfaceSize: CGSize = .zero`.

   One controller per screen is fine for now: `onChange(of: projectID)` cancels it (item 6). Per-project memory of Waly isn't needed.

2. Replace the block

   ```swift
   if let summonID, !model.panes.tools.isEmpty {
       WalyLayer(message: model.waly)
       ...
   }
   ```

   with (placed after the drop highlight and tool-drag glyph, as the last child of the `ZStack`, so Waly sits on top):

   ```swift
   WalyLayer(controller: waly, bounds: surfaceSize)
   ```

   and add `.onGeometryChange(for: CGSize.self) { $0.size } action: { surfaceSize = $0 }` on the `ZStack`, next to `.coordinateSpace(...)`.

   Because `WalyLayer` uses a top-leading frame of the full size, give it `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)` so the bottom-aligned `ZStack` doesn't move it.

3. Replace the `WalyOptionObserver { … }` background with:

   ```swift
   WalyInputObserver(
       tap: { if !frame.isShowingDialog { waly.tap() } },
       pointer: { waly.pointer = $0 }
   )
   .allowsHitTesting(false)
   ```

4. `EmptyStateKeyboard(summon: { summonID = UUID() }, …)` → `EmptyStateKeyboard(summon: { waly.tap() }, …)`.

5. Delete the `.task(id: summonID) { … }` modifier.

6. In `.onChange(of: projectID, initial: true)`, replace `summonID = nil` with `waly.cancel()`.

7. In `.onExitCommand` and the `press.key == .escape` branch, replace `summonID = nil` with `waly.cancel()`.

8. Drop questions: `WorkspaceModel.receive` still sets `model.waly`. Hand it to Waly: add

   ```swift
   .onChange(of: model.waly) { _, question in
       guard let question else { return }
       waly.pendingQuestion = question
       model.waly = nil
   }
   ```

   (Spec: "Summon Waly to see the question". Waly doesn't pop up uninvited.)

9. Until Task 5 sends for real, set a placeholder send that keeps the loop closed:

   ```swift
   .onAppear { waly.onSend = { _ in waly.say(.pill("Done")); waly.apply(.done) } }
   ```

   Task 5 replaces this.

- [ ] **Step 8: Build, test, try it**

Run: `cd apps/mac && swift build && swift test`
Expected: build succeeds; all tests pass, including `WorkspaceModelTests`.

Manual (if you can run the app via `scripts/preview.sh`): open a project, tap ⌥ → the arrow becomes the wand, your words appear beside it; tap ⌥ → the wand stands there, "Done" pill, gone after ~2 s. esc while listening → nothing left behind. ⌥E in a Doc still types é. If you can't run the app, say so in the report.

- [ ] **Step 9: Commit**

```bash
git add apps/mac/Sources/Orion/Workspace apps/mac/Tests/OrionTests/WalyControllerTests.swift apps/mac/Tests/OrionTests/WorkspaceModelTests.swift
git commit -m "Summon Waly with ⌥: wand cursor, live words, tap to send, esc to cancel"
```

---

### Task 5: Sending, replies and the spoken-reply setting

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/Waly/WalyVoice.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift`
- Modify: `apps/mac/Sources/Orion/Shelf/Settings/SettingsView.swift`
- Test: `apps/mac/Tests/OrionTests/WalyControllerTests.swift`

**Interfaces:**
- Consumes: `WalyIntent`, `WalyRequest`, `WalyCircle`, `WalyReplyTracker` (Task 1); `WalyController` (Task 4); `FrameModel.sendStream(_:provider:model:attachmentIDs:starTaskID:build:) async -> Bool`, `FrameModel.selectedStreamModel`, `FrameModel.visibleStream: StreamSnapshot?` (`messages`, `stars`, `screens`); `WorkspaceModel.pendingAttachmentIDs`, `droppedFile`, `panes.tools`, `focused`, `request(_:)`.
- Produces:
  - On `WalyController`: `func track(knownMessageIDs: Set<String>)`, `func observe(_ stream: StreamSnapshot?)`, `@ObservationIgnored var speaker: (@MainActor (String) -> Void)?` (called from `say` when set).
  - `enum WalyVoice` with `static let defaultsKey = "waly.speakReplies"`, `@MainActor static func speak(_ text: String)`.
  - `@MainActor func sendToWaly(_ transcript: String, model: WorkspaceModel, circles: [WalyCircle], extraAttachmentIDs: [String]) async` in `WorkspaceScreen` (Task 6 passes circles and snapshot IDs).

- [ ] **Step 1: Write the failing tests**

Append to `WalyControllerTests`:

```swift
    private func stream(messages: [StreamMessage], stars: [StreamStar] = []) -> StreamSnapshot {
        StreamSnapshot.decode([
            "roomId": "r", "projectId": "p", "currentUserName": "Me",
            "send": ["canSend": true, "orionBusy": false],
            "messages": messages.map { ["id": $0.id, "authorName": $0.authorName, "authorKind": $0.isOrion ? "orion" : "human",
                                         "text": $0.text, "createdAt": "2026-11-27T10:00:00Z", "delivery": "sent"] },
            "stars": stars.map { ["id": $0.id, "sourceMessageId": $0.sourceMessageID, "title": $0.title,
                                  "status": $0.status.rawValue, "createdAt": "2026-11-27T10:00:00Z"] },
        ])!
    }

    @Test func repliesDriveWaly() async {
        let (waly, _, _) = make()
        waly.apply(.tap); waly.apply(.tap) // → thinking
        waly.track(knownMessageIDs: [])
        let me = StreamMessage(id: "me", authorName: "Me", isOrion: false, text: "hi", attachments: [],
                               createdAt: .now, replyToID: nil, delivery: "sent", taskID: nil)
        let answer = StreamMessage(id: "a", authorName: "Orion", isOrion: true, text: "Which colour?", attachments: [],
                                   createdAt: .now, replyToID: "me", delivery: "sent", taskID: nil)
        waly.observe(stream(messages: [me]))
        #expect(waly.state == .working)
        waly.observe(stream(messages: [me, answer]))
        #expect(waly.state == .needsYou)
        #expect(waly.reply == WalyReply(text: "Which colour?", style: .bubble))
    }

    @Test func spokenRepliesUseTheSpeaker() {
        let (waly, _, _) = make()
        var spoken: [String] = []
        waly.speaker = { spoken.append($0) }
        waly.say(.pill("Done"))
        #expect(spoken == ["Done"])
    }
```

Before writing these, read `StreamSnapshot.decode` (`OrionAppCore/Stream/StreamSnapshot.swift` around line 124) and adjust the dictionary keys in the `stream(...)` helper to whatever it really requires (for example the exact `send` fields, the star `status` key, and the `createdAt` format). The helper must produce a non-nil snapshot; add a `#expect(snapshot != nil)`-style guard if useful. Do not change `decode` to suit the test.

Run: `cd apps/mac && swift test --filter WalyControllerTests`
Expected: compile failure (`track`, `observe`, `speaker` missing).

- [ ] **Step 2: Add tracking and speaking to `WalyController`**

Add to `WalyController`:

```swift
    @ObservationIgnored var speaker: (@MainActor (String) -> Void)?
    @ObservationIgnored private var tracker: WalyReplyTracker?

    /// Call right after a successful send with the message IDs that existed before it.
    func track(knownMessageIDs: Set<String>) { tracker = WalyReplyTracker(knownMessageIDs: knownMessageIDs) }

    /// Call whenever the visible stream changes.
    func observe(_ stream: StreamSnapshot?) {
        guard let stream, var tracker else { return }
        let events = tracker.update(messages: stream.messages, stars: stream.stars)
        self.tracker = tracker
        for event in events {
            switch event {
            case .say(let reply): say(reply)
            case .state(let event):
                apply(event)
                if event == .done || event == .stuck { self.tracker = nil }
            }
        }
    }
```

In `say(_:)`, as the first line after `self.reply = reply`, add `speaker?(reply.text)`.

In `summon()`, add `tracker = nil` (a new request replaces the old one; Waly stops reacting to the previous reply).

Run: `cd apps/mac && swift test --filter WalyControllerTests` → all pass.

- [ ] **Step 3: Write `WalyVoice`**

`apps/mac/Sources/Orion/Workspace/Waly/WalyVoice.swift`:

```swift
import AVFAudio
import Foundation

/// Optional: Waly reads its bubble or pill aloud with the Mac's built-in voice.
/// Off by default (Settings → Waly).
enum WalyVoice {
    static let defaultsKey = "waly.speakReplies"
    @MainActor private static let synthesizer = AVSpeechSynthesizer()

    @MainActor static var isEnabled: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }

    @MainActor static func speak(_ text: String) {
        guard isEnabled else { return }
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }
}
```

- [ ] **Step 4: Settings toggle**

In `SettingsView.swift` add `@AppStorage(WalyVoice.defaultsKey) private var speakWaly = false` and a section after "General":

```swift
            Section("Waly") {
                Toggle("Read Waly's replies aloud", isOn: $speakWaly)
            }
```

- [ ] **Step 5: Send for real from `WorkspaceScreen`**

Replace the Task 4 placeholder `.onAppear { waly.onSend = … }` with:

```swift
.onAppear {
    waly.speaker = { WalyVoice.speak($0) }
    waly.onSend = { transcript in await sendToWaly(transcript, model: model, circles: [], extraAttachmentIDs: []) }
}
.onChange(of: frame.visibleStream) { old, new in
    waly.observe(new)
    // A reply that adds canvas screens opens the Canvas (build previews show there too).
    if let old, let new, new.screens.count > old.screens.count, waly.isAwaitingReply {
        model.request(.canvas)
    }
}
```

Add to `WalyController`: `var isAwaitingReply: Bool { tracker != nil }`.

`StreamSnapshot` is `Equatable`, so `onChange(of: frame.visibleStream)` compiles. `model.request(.canvas)` only flashes when Canvas is already open, which is the right signal.

Add to `WorkspaceScreen`:

```swift
    @MainActor
    func sendToWaly(_ transcript: String, model: WorkspaceModel, circles: [WalyCircle], extraAttachmentIDs: [String]) async {
        let (tool, rest) = WalyIntent.parse(transcript)
        if let tool {
            model.request(tool)
            if rest.isEmpty, circles.isEmpty {
                waly.say(.pill("Opened \(tool.title)"))
                waly.apply(.done)
                return
            }
        }
        let body = WalyRequest.body(transcript: tool == nil ? transcript : rest, openTools: model.panes.tools,
                                    focused: model.focused, docsName: model.droppedFile?.lastPathComponent,
                                    circles: circles)
        let known = Set(frame.visibleStream?.messages.map(\.id) ?? [])
        let (provider, chosen) = frame.selectedStreamModel
        let attachments = model.pendingAttachmentIDs + extraAttachmentIDs
        guard await frame.sendStream(body, provider: provider, model: chosen, attachmentIDs: attachments) else {
            frame.errorMessage = nil // Waly says it; no second alert.
            waly.say(.pill("I couldn't send that. Tap ⌥ to try again"))
            waly.apply(.stuck)
            return
        }
        model.pendingAttachmentIDs.removeAll()
        waly.track(knownMessageIDs: known)
        waly.observe(frame.visibleStream)
    }
```

Check `frame.errorMessage` is settable from here (it's used the same way in `accept(_:into:)`). If `sendStream` returns false because there's no visible stream (project still loading), the pill covers it.

- [ ] **Step 6: Build and test**

Run: `cd apps/mac && swift build && swift test`
Expected: all pass.

Manual (if you can run the app): tap ⌥, say "open canvas" → Canvas opens, "Opened Canvas" pill. Tap ⌥, say "write a two line welcome message", tap ⌥ → the wand sways (working), then a pill or bubble with Orion's reply; Classic view shows the same message in the chat. Turn on Settings → Waly → "Read Waly's replies aloud" and hear the next reply.

- [ ] **Step 7: Commit**

```bash
git add apps/mac/Sources/Orion apps/mac/Tests/OrionTests/WalyControllerTests.swift
git commit -m "Waly sends what you say and answers in a bubble or pill"
```

---

### Task 6: Circle things while you talk

**Files:**
- Create: `apps/mac/Sources/Orion/Workspace/Waly/CircleOverlay.swift`
- Create: `apps/mac/Sources/Orion/Workspace/Waly/WalyCapture.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/Waly/WalyController.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/Panes/BrowserPane.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/WorkspaceModel.swift`
- Modify: `apps/mac/Sources/Orion/Workspace/WorkspaceScreen.swift`
- Test: `apps/mac/Tests/OrionTests/WalyControllerTests.swift`

**Interfaces:**
- Consumes: `WalyController` (Tasks 4–5), `WalyCircle` (Task 1), `sendToWaly(_:model:circles:extraAttachmentIDs:)` (Task 5), `FrameModel.stageStreamAttachment(_ url: URL) async -> String?`, `WorkspaceToolDrag.coordinateSpace`.
- Produces:
  - On `WalyController`: `private(set) var strokes: [[CGPoint]]`, `func beginStroke(at: CGPoint)`, `func extendStroke(to: CGPoint)`, `func endStroke()`, `func takeStrokes() -> [[CGPoint]]` (returns and keeps them for the 600 ms fade, then clears), `private(set) var strokesFading: Bool`.
  - `struct WalyPaneCapture { let capture: @MainActor (CGRect) async -> (png: Data?, detail: String?) }` — rect in workspace coordinates.
  - On `WorkspaceModel`: `var captures: [WorkspaceTool: WalyPaneCapture]` and `var paneRects: [WorkspaceTool: CGRect]` (workspace coordinates).
  - `struct CircleOverlay: View` with `init(controller: WalyController)`.
  - `enum WalyCapture` with `@MainActor static func circles(for strokes: [[CGPoint]], model: WorkspaceModel) async -> [(circle: WalyCircle, png: Data?)]` and `static func bounds(of stroke: [CGPoint]) -> CGRect`.

- [ ] **Step 1: Write the failing tests**

Append to `WalyControllerTests`:

```swift
    @Test func strokesOnlyWhileListening() async {
        let (waly, _, _) = make()
        waly.beginStroke(at: .zero)
        #expect(waly.strokes.isEmpty)
        waly.tap(); await waly.settle()
        waly.beginStroke(at: CGPoint(x: 1, y: 1))
        #expect(waly.state == .pointing)
        waly.extendStroke(to: CGPoint(x: 5, y: 5))
        waly.endStroke()
        #expect(waly.state == .listening)
        #expect(waly.strokes == [[CGPoint(x: 1, y: 1), CGPoint(x: 5, y: 5)]])
        #expect(waly.takeStrokes().count == 1)
        #expect(waly.strokesFading)
    }

    @Test func circleBoundsCoverTheStroke() {
        #expect(WalyCapture.bounds(of: [CGPoint(x: 10, y: 20), CGPoint(x: 40, y: 5), CGPoint(x: 25, y: 60)])
                == CGRect(x: 10, y: 5, width: 30, height: 55))
    }

    @Test func escClearsStrokes() async {
        let (waly, _, _) = make()
        waly.tap(); await waly.settle()
        waly.beginStroke(at: .zero); waly.extendStroke(to: CGPoint(x: 3, y: 3)); waly.endStroke()
        waly.cancel()
        #expect(waly.strokes.isEmpty)
    }
```

Run: `cd apps/mac && swift test --filter WalyControllerTests` → compile failure.

- [ ] **Step 2: Strokes on `WalyController`**

Add:

```swift
    private(set) var strokes: [[CGPoint]] = []
    private(set) var strokesFading = false
    @ObservationIgnored private var fadeTimer: Task<Void, Never>?

    func beginStroke(at point: CGPoint) {
        guard state == .listening || state == .pointing else { return }
        if strokesFading { strokes = []; strokesFading = false }
        strokes.append([point])
        apply(.dragBegan)
    }

    func extendStroke(to point: CGPoint) {
        guard state == .pointing, !strokes.isEmpty else { return }
        strokes[strokes.count - 1].append(point)
    }

    func endStroke() {
        guard state == .pointing else { return }
        if let last = strokes.last, last.count < 2 { strokes.removeLast() }
        apply(.dragEnded)
    }

    /// Hands the strokes to the sender and fades the trail out 600 ms later.
    func takeStrokes() -> [[CGPoint]] {
        let taken = strokes
        strokesFading = true
        fadeTimer?.cancel()
        fadeTimer = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled, let self else { return }
            self.strokes = []
            self.strokesFading = false
        }
        return taken
    }
```

In `cancel()`, add `strokes = []` and `strokesFading = false`. In `summon()`, add `strokes = []`.

In `send()`, the strokes must be taken before the async work: change the signature of `onSend` to `(@MainActor (String, [[CGPoint]]) async -> Void)?`, call `let strokes = takeStrokes()` right after `apply(.tap)` in `send()`, and pass `await self.onSend?(text, strokes)`. Update the existing tests: `waly.onSend = { text, _ in sent.append(text) }`.

Run the controller tests → pass.

- [ ] **Step 3: `CircleOverlay`**

`apps/mac/Sources/Orion/Workspace/Waly/CircleOverlay.swift`:

```swift
import OrionDesignSystem
import SwiftUI

/// While Waly listens, dragging draws an Orion blue trail around what "this" means.
/// It only takes the mouse while listening; otherwise clicks go to the panes.
struct CircleOverlay: View {
    let controller: WalyController
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let listening = controller.state == .listening || controller.state == .pointing
        Canvas { context, _ in
            for stroke in controller.strokes where stroke.count > 1 {
                var path = Path()
                path.addLines(stroke)
                context.stroke(path, with: .color(OrionColorRole.focus.resolve(in: scheme)),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
        }
        .opacity(controller.strokesFading ? 0 : 1)
        .animation(.easeOut(duration: 0.6), value: controller.strokesFading)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named(WorkspaceToolDrag.coordinateSpace))
                .onChanged { value in
                    if controller.state == .listening { controller.beginStroke(at: value.startLocation) }
                    controller.extendStroke(to: value.location)
                }
                .onEnded { _ in controller.endStroke() },
            including: listening ? .all : .none
        )
        .allowsHitTesting(listening)
        .accessibilityHidden(true)
    }
}
```

The overlay fills the workspace root, so its local coordinates match the named space; using the named space keeps it right even if padding changes.

- [ ] **Step 4: Pane captures**

In `WorkspaceModel` add:

```swift
    /// Where each open pane sits (workspace coordinates) and how to take its picture.
    var paneRects: [WorkspaceTool: CGRect] = [:]
    var captures: [WorkspaceTool: WalyPaneCapture] = [:]
```

and in `close(_:)` add `paneRects[tool] = nil; captures[tool] = nil`.

`apps/mac/Sources/Orion/Workspace/Waly/WalyCapture.swift`:

```swift
import AppKit
import OrionAppCore
import WebKit

/// How a pane takes a picture of a circled spot, and says what's there.
/// The rect is in workspace coordinates; each pane converts it to its own.
struct WalyPaneCapture {
    let capture: @MainActor (CGRect) async -> (png: Data?, detail: String?)
}

enum WalyCapture {
    static func bounds(of stroke: [CGPoint]) -> CGRect {
        guard let first = stroke.first else { return .null }
        return stroke.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// One circle per stroke: the pane under the stroke's centre, its picture and detail.
    @MainActor
    static func circles(for strokes: [[CGPoint]], model: WorkspaceModel) async -> [(circle: WalyCircle, png: Data?)] {
        var result: [(circle: WalyCircle, png: Data?)] = []
        for stroke in strokes {
            let rect = bounds(of: stroke)
            let centre = CGPoint(x: rect.midX, y: rect.midY)
            guard let tool = model.panes.tools.first(where: { model.paneRects[$0]?.contains(centre) == true }) else { continue }
            let captured = await model.captures[tool]?.capture(rect) ?? (nil, nil)
            result.append((WalyCircle(tool: tool, detail: captured.detail), captured.png))
        }
        return result
    }

    /// Picture of part of a WKWebView. `local` is in the web view's own coordinates (top-left origin).
    @MainActor
    static func snapshot(_ webView: WKWebView, local: CGRect) async -> Data? {
        let clipped = local.intersection(webView.bounds)
        guard !clipped.isNull, clipped.width > 2, clipped.height > 2 else { return nil }
        let configuration = WKSnapshotConfiguration()
        configuration.rect = clipped
        guard let image = try? await webView.takeSnapshot(configuration: configuration) else { return nil }
        return png(image)
    }

    static func png(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// Script for "what's under this point" in a web page: tag plus a short label.
    static let elementScript = """
    const e = document.elementFromPoint(x, y);
    if (!e) return null;
    const label = (e.getAttribute('aria-label') || e.innerText || e.getAttribute('alt') || '').trim().replace(/\\s+/g, ' ').slice(0, 60);
    return label ? `${e.tagName.toLowerCase()} “${label}”` : e.tagName.toLowerCase();
    """
}
```

If `takeSnapshot(configuration:)` isn't available as `async` in this SDK, use `withCheckedContinuation` around `takeSnapshot(with:completionHandler:)`.

**Browser.** In `BrowserPane.swift` add a parameter `var register: (WalyPaneCapture?) -> Void = { _ in }` and `@State private var webFrame: CGRect = .zero`. On the `WebView(page)` add:

```swift
.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkspaceToolDrag.coordinateSpace)) } action: { webFrame = $0 }
```

and on the pane's outer `VStack`:

```swift
.onAppear {
    register(WalyPaneCapture { rect in
        let local = rect.offsetBy(dx: -webFrame.minX, dy: -webFrame.minY)
            .intersection(CGRect(origin: .zero, size: webFrame.size))
        guard !local.isNull, local.width > 2, local.height > 2 else { return (nil, nil) }
        let png = try? await page.exported(as: .image(region: .rect(local)))
        let detail = try? await page.callJavaScript(WalyCapture.elementScript,
                                                    arguments: ["x": local.midX, "y": local.midY]) as? String
        return (png, detail)
    })
}
.onDisappear { register(nil) }
```

`exported(as: .image…)` returns `Data` (PNG). If it turns out to be another image format, convert through `NSImage(data:)` + `WalyCapture.png`.

**Canvas.** The canvas board shares the app's one `WKWebView` (`webView` in `WorkspaceScreen`). Add `@State private var canvasFrame: CGRect = .zero` to `WorkspaceScreen`. In `paneContent`, for `.canvas`:

```swift
case .canvas:
    CanvasBoard(frame: frame, webView: webView)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkspaceToolDrag.coordinateSpace)) } action: { canvasFrame = $0 }
        .onAppear {
            model.captures[.canvas] = WalyPaneCapture { rect in
                let local = rect.offsetBy(dx: -canvasFrame.minX, dy: -canvasFrame.minY)
                return (await WalyCapture.snapshot(webView, local: local), nil)
            }
        }
```

This assumes `CanvasBoard` lays the web view out to fill the pane. Open `Project/CanvasBoard.swift` and check; if the web view is inset (a header, a toolbar), subtract that inset from `local`. Canvas node IDs and live-preview source lookup are a follow-up (see Self-review); the picture plus "Canvas" goes now.

**Docs.** No capture: a circle over Docs sends "Circled: Docs." with no picture.

**Pane rects.** In `paneArea`, after `.offset(x: rect.minX, y: rect.minY)` add:

```swift
.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(WorkspaceToolDrag.coordinateSpace)) } action: { model.paneRects[tool] = $0 }
```

and pass `register: { model.captures[.browser] = $0 }` into `BrowserPane(...)`.

- [ ] **Step 5: Send circles with the request**

In `WorkspaceScreen`:

1. Add `CircleOverlay(controller: waly)` to the `ZStack` directly above `paneArea(...)`'s siblings and below `WalyLayer` (just before `WalyLayer`), with `.frame(maxWidth: .infinity, maxHeight: .infinity)`.
2. Change the `onSend` wiring to:

```swift
waly.onSend = { transcript, strokes in
    let captured = await WalyCapture.circles(for: strokes, model: model)
    var ids: [String] = []
    for item in captured {
        guard let png = item.png else { continue }
        let url = FileManager.default.temporaryDirectory.appending(path: "waly-circle-\(UUID().uuidString).png")
        guard (try? png.write(to: url)) != nil else { continue }
        if let id = await frame.stageStreamAttachment(url) { ids.append(id) }
        try? FileManager.default.removeItem(at: url)
    }
    await sendToWaly(transcript, model: model, circles: captured.map(\.circle), extraAttachmentIDs: ids)
}
```

Spec note: if build requests can't take images yet, the text "Circled: Browser button “Sign up”" still goes, and the picture rides along as an attachment where the server supports it. Do not add any build-specific branching here.

- [ ] **Step 6: Build and test**

Run: `cd apps/mac && swift build && swift test` → all pass.

Manual (if you can run the app): open Browser on any page, tap ⌥, say "what is this", drag a circle round a button, tap ⌥ → the trail fades in ~0.6 s; Classic view shows the message ending in `Circled: Browser button “…”.` with an image attachment. Clicks into panes work normally when Waly isn't listening.

- [ ] **Step 7: Commit**

```bash
git add apps/mac/Sources/Orion/Workspace apps/mac/Tests/OrionTests/WalyControllerTests.swift
git commit -m "Circle things while talking to Waly; send a picture and what's under it"
```

---

### Task 7: Runbook, spec status and clean-up

**Files:**
- Modify: `docs/runbooks/orion-mac.md`
- Modify: `docs/superpowers/specs/2026-11-26-waly-workspace-design.md`

- [ ] **Step 1: Runbook checks**

Add a "Waly voice (Part 2)" checklist to `docs/runbooks/orion-mac.md` under the existing workspace section:

```markdown
### Waly voice (Part 2)

1. First summon: tap ⌥ in a project. macOS asks for the microphone, then speech recognition. Allow both.
2. Say "no" to the microphone (reset with `tccutil reset Microphone com.orion.app`): Waly's bubble explains and points to System Settings. Docs, Canvas and Browser still work.
3. Live words: tap ⌥, talk; your words appear beside the wand as you speak. First time only: "Getting Waly's ears ready…" while the speech model downloads.
4. Tap ⌥ to send: the arrow comes back, the wand sways at that spot, then a pill ("Done.") or a typing bubble for a question. The message is in Classic view's chat.
5. Silence: tap ⌥ twice without talking → "Didn't catch that. Tap ⌥ and try again", gone after 3 s.
6. esc while listening: nothing is sent; the wand and words disappear.
7. "Open canvas" opens Canvas instantly with an "Opened Canvas" pill; nothing is sent.
8. Circle: with Browser open, tap ⌥, drag round a button, say "make this blue", tap ⌥. The trail fades; the message ends "Circled: Browser button “…”." with a picture attached.
9. Typing: ⌥E in Docs types é and does not summon Waly. Holding ⌥ for half a second does nothing.
10. Drop a PDF: no wand appears. Tap ⌥: the bubble asks "What do you want me to do with <name>?".
11. Settings → Waly → "Read Waly's replies aloud": the next reply is spoken. Off by default.
12. Reduce Motion on: the wand stays still in every state; the bubble shows its text at once.
```

- [ ] **Step 2: Spec status**

At the top of the spec, change `Status: draft for approval` to `Status: Part 1 shipped; Part 2 (voice) built 2026-11-27`. Under "Self-review notes", add:

```markdown
- **Follow-up (not in Part 2):** circling the Canvas sends a picture but not the canvas node ID, and
  circling a live Build preview doesn't yet ask `PreviewEditor` for the source location. Both need a
  small "what's at this point" call in the web board and the preview overlay.
```

- [ ] **Step 3: Full verification**

Run, from the repo root:

```bash
(cd apps/mac && swift build && swift test) && (cd packages/orion-design-system && swift test)
```

Expected: everything passes. Report the test counts.

- [ ] **Step 4: Commit**

```bash
git add docs/runbooks/orion-mac.md docs/superpowers/specs/2026-11-26-waly-workspace-design.md
git commit -m "Runbook and spec: Waly voice checks and status"
```

---

## Self-review

**Spec coverage (Part 2, steps 5–8):**
- 5a `OptionTapDetector`, `WalyState`, `WalyReplyStyle` with tests → Task 1 (`WalyReply` is the reply-style type).
- 5b `WalyListener` + permissions → Task 2.
- 5c pixel art, flipped cursor, nine state animations → Task 3 (the existing wand SVG, animated in code; no new raster art).
- 6 summon flow: tap → cursor → live transcript pill → tap to send / esc → Task 4.
- 7 `CircleOverlay` + snapshots + element resolution → Task 6. Browser gets a picture and the element under the circle. Canvas gets a picture only; node ID and live-preview source lookup are written down as a follow-up in Task 7 rather than hidden.
- 8 `WalyRequest`, local open intents, `WalyReplyWatcher`, bubble and pill, spoken setting → Tasks 1 and 5 (`WalyReplyTracker` + `WalyController.observe` replace the watcher class).
- Opening panes from replies: new screens open/flash Canvas. Build previews show inside Canvas in this app, so "a build preview opens Browser" becomes "opens Canvas". Decision recorded here.
- Drop question: shown on the next summon (Part 1 rule kept: no uninvited wand).
- "Waly flies to the spot it's working on": the figure stands where you sent from (your pointer). Moving to a pane Waly opened is not done; small follow-up.

**Placeholder scan:** none left; every code step has its code.

**Type consistency:** `onSend` starts as `(String) async` in Task 4 and becomes `(String, [[CGPoint]]) async` in Task 6, which also updates the Task 4 tests. `WalyMessage` is a typealias of `WalyReply`. `WalyListenerFailure.message` is used by `WalyController.summon`. `WalyReplyTracker.Event` cases match `WalyController.observe`.
