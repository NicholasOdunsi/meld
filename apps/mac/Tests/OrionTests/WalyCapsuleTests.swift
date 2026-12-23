import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI
import Testing
@testable import Orion

@MainActor
struct WalyCapsuleTests {
    @Test func capsuleFollowsStateAndForegroundInteraction() {
        func layout(_ state: WalyState, chat: Bool = false, list: Bool = false, tasks: Bool = false) -> WalyCapsuleLayout {
            .init(state: state, chat: chat, list: list, hasItems: tasks)
        }
        for state in WalyState.allCases {
            let expected: WalyCapsuleLayout = switch state {
            case .summoned, .listening, .pointing: .listening
            case .thinking, .working: .working
            default: .idle
            }
            #expect(layout(state) == expected)
        }
        #expect(layout(.pointing, list: true, tasks: true) == .listening)
        #expect(layout(.working, chat: true, tasks: true) == .chat)
        #expect(layout(.resting, tasks: true) == .working)
        #expect(layout(.done, list: true, tasks: true) == .list)
        #expect(layout(.resting, list: true) == .idle)
    }

    @Test func transcriptGrowsThenFadesTheLeadingEdge() {
        typealias Transcript = WalyCapsuleLayout.Transcript
        let short = Transcript("Move", available: 1000)
        let medium = Transcript("Move the headline up", available: 1000)
        let long = Transcript(String(repeating: "Move the headline up ", count: 12), available: 1000)
        #expect(short.width >= 250)
        #expect(short.width < 280)
        #expect(medium.width > short.width)
        #expect(!medium.fadesLeadingEdge)
        #expect(long.width == 524)
        #expect(long.fadesLeadingEdge)
        #expect(Transcript("Move the headline up", available: 270).fadesLeadingEdge)
    }

    /// The owner's bubble is the accent over the black capsule. White on it must pass WCAG AA.
    @Test func bubblesLeaveRoomAndKeepWhiteReadable() throws {
        let accent = try #require(NSColor(OrionColor.dayBreakBlue.color).usingColorSpace(.sRGB))
        let black = try #require(NSColor(OrionColor.black.color).usingColorSpace(.sRGB))
        let share = WalyCapsuleLayout.ownBubbleOpacity
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        func mixed(_ channel: KeyPath<NSColor, CGFloat>) -> Double {
            linear(Double(accent[keyPath: channel]) * share + Double(black[keyPath: channel]) * (1 - share))
        }
        let luminance = 0.2126 * mixed(\.redComponent) + 0.7152 * mixed(\.greenComponent) + 0.0722 * mixed(\.blueComponent)
        #expect(1.05 / (luminance + 0.05) >= 4.5)

        for width: CGFloat in [300, 360, 524] {
            let part = WalyCapsuleLayout.bubbleWidth(in: width) / (width - 2 * WalyCapsuleLayout.inset)
            #expect(part > 0.8 && part <= 0.85)
        }
    }

    @Test func answersAreLetteredInOrder() {
        #expect((0..<3).map(WalyCapsuleLayout.answerLetter) == ["A", "B", "C"])
    }

    @Test func expandFreezesPartialAndSendsEditedDraftWithCircles() async {
        let listener = FakeListener()
        let waly = WalyController(listener: listener, cursor: { _ in })
        var sent: [String] = []
        var circles: [[CGPoint]] = []
        waly.onSend = { text, strokes in sent.append(text); circles = strokes }
        waly.tap()
        await waly.settle()
        listener.transcript = "Move this"
        waly.beginStroke(at: .zero)
        waly.extendStroke(to: CGPoint(x: 20, y: 20))
        waly.endStroke()
        listener.heard = "Move this now"
        await waly.expandChat()
        listener.transcript = "Late partial"
        #expect(waly.chatOpen && !waly.state.isListening)
        #expect(listener.stopped == 1)
        #expect(listener.cancelled == 0)
        #expect(waly.draft == "Move this now")
        #expect(sent.isEmpty)
        waly.draft += " up"
        waly.collapse()
        await waly.expandChat()
        waly.sendDraft()
        await waly.settle()
        #expect(sent == ["Move this now up"])
        #expect(circles == [[.zero, CGPoint(x: 20, y: 20)]])
        #expect(waly.draft.isEmpty)
        waly.say(.pill("Moved"))
        #expect(waly.messages.map(\.text) == ["Move this now up", "Moved"])
        #expect(waly.messages.map(\.fromUser) == [true, false])
        waly.cancelAll()
        #expect(waly.messages.isEmpty)
    }

    @Test func workListTracksReplacementsProgressQueueAndCompletion() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.beginPlanning(session: 1, request: "Draw home")
        waly.beginJob(session: 1, title: "Home", tool: "create_screen", targets: [], progress: "Home")
        waly.noteJobProgress(session: 1, "Drawing\nMore details", speak: false)
        waly.beginJob(session: 2, title: "Finished", tool: "done", targets: [], progress: "Ready")
        waly.beginPlanning(session: 3, request: "Change pricing")
        waly.jobs.enqueue(session: 3, title: "Pricing", tool: "edit_screen", targets: [])
        let items = WalyWorkItem.items(waly.jobs)
        #expect(items.map(\.title) == ["Home", "Pricing"])
        #expect(items.map(\.status) == ["Drawing", "Queued"])
        #expect(items.map(\.symbol) == ["photo", "photo"])
        #expect(items.filter { !$0.waiting }.count == 1)
        #expect(WalyWorkItem(id: 9, title: "Notes", status: "Writing", tool: "write_doc", waiting: false).symbol == "doc.text")
        #expect(WalyWorkItem(id: 8, title: "Flow", status: "Working", tool: "design_flow", waiting: false).symbol == "list.bullet")
        waly.endJob(session: 1)
        #expect(WalyWorkItem.items(waly.jobs).map(\.id) == [3])
    }

    @Test func escapeCollapsesAndReturnSendsTheDraft() {
        #expect(WalyCapsuleKeys.command(keyCode: 53, modifiers: [], editing: false, marked: false) == .collapse)
        #expect(WalyCapsuleKeys.command(keyCode: 36, modifiers: [], editing: true, marked: false) == .send)
        #expect(WalyCapsuleKeys.command(keyCode: 76, modifiers: [], editing: true, marked: false) == .send)
        #expect(WalyCapsuleKeys.command(keyCode: 36, modifiers: .shift, editing: true, marked: false) == nil)
        #expect(WalyCapsuleKeys.command(keyCode: 36, modifiers: [], editing: false, marked: false) == nil)
        #expect(WalyCapsuleKeys.command(keyCode: 36, modifiers: [], editing: true, marked: true) == nil)
        #expect(WalyCapsuleKeys.command(keyCode: 53, modifiers: .command, editing: true, marked: false) == nil)
        #expect(WalyCapsuleKeys.command(keyCode: 53, modifiers: [], editing: true, marked: true) == nil)
    }

    /// Local only: `WALY_CAPSULE_SNAPSHOTS=/path swift test --filter renderCapsuleStates`.
    /// Captures the real floating panel, not a stand-in window.
    @Test func renderCapsuleStates() async throws {
        guard let root = ProcessInfo.processInfo.environment["WALY_CAPSULE_SNAPSHOTS"] else { return }
        let dir = URL(fileURLWithPath: root, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let listener = FakeListener()
        let listening = WalyController(listener: listener, cursor: { _ in })
        listening.apply(.tap)
        listening.apply(.ready)
        listener.transcript = "Include the latest feedback"
        try await capturePanel(listening, name: "listening", in: dir, settle: 0.8)

        listener.transcript = "Include the latest feedback from design and highlight the three biggest changes since our last review."
        try await capturePanel(listening, name: "talking", in: dir, settle: 1.8)

        let idle = WalyController(listener: FakeListener(), cursor: { _ in })
        try await capturePanel(idle, name: "idle", in: dir, settle: 0.4)

        let busy = workingController()
        try await capturePanel(busy, name: "working", in: dir, settle: 0.4)
        busy.listOpen = true
        try await capturePanel(busy, name: "list", in: dir, settle: 0.5)

        let chat = WalyController(listener: FakeListener(), cursor: { _ in })
        await chat.expandChat()
        chat.draft = "What changed on the home page?"
        chat.sendDraft()
        await chat.settle()
        chat.say(.init(text: "I updated the headline and the pricing section.", style: .bubble))
        chat.cancel()
        await chat.expandChat()
        chat.draft = "Include the latest feedback from design and highlight the three biggest changes since our last review."
        try await capturePanel(chat, name: "chat", in: dir, settle: 0.8)

        chat.draft = String(repeating: "Keep going until the composer scrolls. ", count: 8)
        try await capturePanel(chat, name: "chat-scroll", in: dir, settle: 0.5)
        try await capturePanel(chat, name: "chat-light", in: dir, settle: 0.5, appearance: NSAppearance(named: .aqua))
        try await captureBubbles(in: dir)
    }

    /// Replies, the owner's messages and questions, with sample words.
    private func captureBubbles(in dir: URL) async throws {
        let long = String(repeating: "I looked at the pricing page again. ", count: 14)
        let short = WalyController(listener: FakeListener(), cursor: { _ in })
        short.say(.pill("Done"))
        try await capturePanel(short, name: "reply-short", in: dir, settle: 0.8)

        let scrolling = WalyController(listener: FakeListener(), cursor: { _ in })
        scrolling.say(.init(text: long, style: .bubble))
        try await capturePanel(scrolling, name: "reply-typing", in: dir, settle: 0.6)
        try await capturePanel(scrolling, name: "reply-long", in: dir, settle: 16)

        let busy = workingController()
        busy.say(.init(text: "I updated the headline and the pricing section.", style: .bubble))
        try await capturePanel(busy, name: "reply-working", in: dir, settle: 2.5)

        let asking = WalyController(listener: FakeListener(), cursor: { _ in })
        asking.say(.init(text: "That part is built by code, so it can't be moved here.", style: .bubble))
        asking.prompt = .init(message: "Open the live site on Canvas?", acceptTitle: "Show the site on Canvas",
                              declineTitle: "Just answer", accept: {}, decline: {})
        try await capturePanel(asking, name: "question", in: dir, settle: 3)

        let choosing = WalyController(listener: FakeListener(), cursor: { _ in })
        choosing.prompt = .init(message: "Merge and release the first step of the new Waly?",
                                acceptTitle: "Merge and release now", declineTitle: "Fix the leftovers first",
                                accept: {}, decline: {}, others: [.init(title: "Show me what changed first", choose: {})])
        try await capturePanel(choosing, name: "question-three", in: dir, settle: 3)
        try capture(VStack(spacing: 2) {
            WalyAnswerFace(letter: "A", label: Text("Merge and release now"))
            WalyAnswerFace(letter: "B", label: Text("Fix the leftovers first"), hovered: true)
            WalyAnswerFace(letter: "C", label: Text("Keyboard focus looks like this"), focused: true)
        }.frame(width: 300).padding(14).background(OrionColor.black.color), name: "answer-states", in: dir)

        let talk = WalyController(listener: FakeListener(), cursor: { _ in })
        await talk.expandChat()
        for (words, answer) in [("Make the headline shorter.", "Done."),
                                ("if grok is taking too much time can you use claude or something",
                                 "Yes. I'm switching the last merge and release to Sonnet now. It should be quicker.")] {
            talk.draft = words
            talk.sendDraft()
            await talk.settle()
            talk.say(.init(text: answer, style: .bubble))
            talk.cancel()
            await talk.expandChat()
        }
        try await capturePanel(talk, name: "conversation", in: dir, settle: 0.8)
        try await capturePanel(talk, name: "conversation-contrast", in: dir, settle: 0.8,
                               appearance: NSAppearance(named: .accessibilityHighContrastDarkAqua))
        talk.note("Open the live site on Canvas?")
        talk.prompt = .init(message: "Open the live site on Canvas?", acceptTitle: "Show the site on Canvas",
                            declineTitle: "Just answer", accept: {}, decline: {})
        try await capturePanel(talk, name: "chat-question", in: dir, settle: 0.8)
    }

    private func capture(_ view: some View, name: String, in dir: URL) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let data = try #require(renderer.nsImage?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?
            .representation(using: .png, properties: [:]))
        try data.write(to: dir.appendingPathComponent("\(name).png"))
    }

    private func workingController() -> WalyController {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        waly.apply(.working)
        waly.beginJob(session: 0, title: "Home page", tool: "edit_screen", targets: [], progress: "Editing")
        waly.beginJob(session: 2, title: "Review notes", tool: "write_doc", targets: [], progress: "Outlining")
        waly.beginJob(session: 3, title: "Checkout flow", tool: "design_flow", targets: [], progress: "Screen 2 of 5")
        return waly
    }

    private func capturePanel(_ controller: WalyController, name: String, in dir: URL, settle: TimeInterval,
                              appearance: NSAppearance? = NSAppearance(named: .darkAqua)) async throws {
        for window in NSApplication.shared.windows where window is WalyPanelAnchor.Panel {
            window.orderOut(nil)
        }
        let main = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 720, height: 480),
                            styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.appearance = appearance
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: controller, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 360, width: 10, height: 10)
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        try await Task.sleep(for: .seconds(settle))
        var panel: WalyPanelAnchor.Panel?
        var last = CGSize.zero
        var stable = 0
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(50))
            panel = NSApplication.shared.windows.first { $0 is WalyPanelAnchor.Panel && $0.isVisible } as? WalyPanelAnchor.Panel
            guard let panel, panel.frame.width > 40, panel.frame.height > 40 else { continue }
            if panel.frame.size == last { stable += 1 } else { stable = 0; last = panel.frame.size }
            if stable >= 4 { break }
        }
        let shown = try #require(panel)
        let view = try #require(shown.contentView)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            Issue.record("No bitmap for \(name)")
            shown.orderOut(nil)
            main.close()
            return
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try data.write(to: dir.appendingPathComponent("\(name).png"))
        shown.orderOut(nil)
        main.close()
    }
}
