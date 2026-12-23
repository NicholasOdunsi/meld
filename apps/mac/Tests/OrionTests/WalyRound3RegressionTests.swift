import AppKit
import Observation
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

@MainActor @Observable
private final class MicListener: WalyListening {
    var transcript = ""
    var isPreparing = false
    var heard = ""
    var on = false
    var startDelay = 0
    var stopDelay = 50
    func start() async throws(WalyListenerFailure) {
        transcript = ""
        if startDelay > 0 { try? await Task.sleep(for: .milliseconds(startDelay)) }
        on = true
    }
    func stop() async -> String {
        on = false
        try? await Task.sleep(for: .milliseconds(stopDelay))
        return heard
    }
    func cancel() { on = false }
}

private final class SpacedWindow: NSWindow {
    var onThisSpace = true
    override var isOnActiveSpace: Bool { onThisSpace }
}

@MainActor @Observable
private final class Dialog {
    var showing = false
}

@MainActor
@Suite(.serialized)
struct WalyRound3RegressionTests {
    private struct Stage: View {
        let waly: WalyController
        let dialog: Dialog

        var body: some View {
            Color.gray.background {
                if !dialog.showing {
                    // GitHub's Mac image turns Reduce Motion on. These checks cover the glide.
                    WalyPanelAnchor(controller: waly, isActive: { true }, reduceMotion: false).allowsHitTesting(false)
                }
                WalyInputObserver(controller: waly, tap: { waly.tap() }, escape: { waly.collapse() }).allowsHitTesting(false)
            }
        }
    }

    private func stage(_ waly: WalyController, dialog: Dialog = Dialog(),
                       size: CGSize = .init(width: 700, height: 500)) -> SpacedWindow {
        let main = SpacedWindow(contentRect: CGRect(origin: CGPoint(x: 80, y: 80), size: size),
                                styleMask: [.titled, .miniaturizable, .resizable], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.contentView = NSHostingView(rootView: Stage(waly: waly, dialog: dialog))
        main.setContentSize(size)
        main.orderFrontRegardless()
        return main
    }

    private func close(_ main: NSWindow) {
        main.contentView = NSView()
        main.close()
    }

    private func wait(_ milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<300 where !done() { try await wait(10) }
    }

    private func panel(_ main: NSWindow) throws -> WalyPanelAnchor.Panel {
        try #require(main.childWindows?.compactMap { $0 as? WalyPanelAnchor.Panel }.first)
    }

    private func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  characters: "", charactersIgnoringModifiers: "",
                                                  isARepeat: false, keyCode: code))
        NSApp.sendEvent(event)
    }

    private func click(_ window: NSWindow, _ point: CGPoint) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil,
                                                        eventNumber: 0, clickCount: 1, pressure: 1))
            NSApp.sendEvent(event)
            try await wait(40)
        }
    }

    /// Stop, Send and Expand are 36 wide, 8 apart, with the margin at the right edge.
    @Test func theCapsuleButtonsWorkWhileListening() async throws {
        let margin = WalyCapsuleLayout.inset + 18
        for (name, fromRight) in [("Stop", margin + 88), ("Send", margin + 44), ("Expand", margin)] {
            let listener = MicListener()
            let waly = WalyController(listener: listener, cursor: { _ in })
            var sent: [String] = []
            waly.onSend = { text, _ in sent.append(text) }
            let main = stage(waly)
            try await wait(300)
            waly.tap()
            await waly.settle()
            listener.transcript = "Move the headline up"
            listener.heard = listener.transcript
            try await wait(800)
            let capsule = try panel(main)
            waly.pointer = CGPoint(x: 400, y: 100)
            try await click(capsule, CGPoint(x: capsule.frame.width - fromRight, y: capsule.frame.height - 29))
            try await until { !waly.state.isListening }
            await waly.settle()
            #expect(!waly.state.isListening, "\(name)")
            #expect(!listener.on, "\(name)")
            #expect(waly.pointer == CGPoint(x: 400, y: 100), "\(name)")
            #expect(sent == (name == "Send" ? ["Move the headline up"] : []), "\(name)")
            #expect(waly.chatOpen == (name == "Expand"), "\(name)")
            waly.cancelAll()
            close(main)
        }
    }

    @Test func theMicrophoneStopsWheneverTheCapsuleHides() async throws {
        enum Hide: CaseIterable { case minimised, dialog, anotherSpace }
        for hide in Hide.allCases {
            let listener = MicListener()
            let waly = WalyController(listener: listener, cursor: { _ in })
            let dialog = Dialog()
            let main = stage(waly, dialog: dialog)
            try await wait(300)
            waly.tap()
            await waly.settle()
            listener.transcript = "Move the headline up"
            listener.heard = listener.transcript
            #expect(listener.on)
            switch hide {
            case .minimised: main.miniaturize(nil)
            case .dialog: dialog.showing = true
            case .anotherSpace:
                main.onThisSpace = false
                NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification,
                                                           object: NSWorkspace.shared)
            }
            try await until { !listener.on && !waly.draft.isEmpty }
            #expect(!listener.on, "\(hide)")
            #expect(waly.draft == "Move the headline up", "\(hide)")
            #expect(!waly.state.isListening, "\(hide)")
            if hide == .minimised { main.deminiaturize(nil) }
            waly.cancelAll()
            close(main)
        }
    }

    @Test func theWindowGrowsFirstAndShrinksAfterTheGlide() async throws {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        var asked: [(size: CGSize, at: ContinuousClock.Instant)] = []
        let host = NSHostingView(rootView: WalyCapsule(controller: waly, room: CGSize(width: 676, height: 476),
                                                       resize: { asked.append(($0, .now)) })
            .environment(\._accessibilityReduceMotion, false))
        let main = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 500, height: 400), styleMask: [.titled],
                            backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.contentView = host
        main.orderFrontRegardless()
        try await wait(400)
        #expect(asked.last?.size == CGSize(width: 210, height: 58))

        await waly.expandChat()
        try await wait(900)
        let open = try #require(asked.last?.size)
        #expect(open.width == 360)
        #expect(open.height > 58)

        asked = []
        let closing = ContinuousClock.now
        waly.collapse()
        try await until { asked.last?.size == CGSize(width: 210, height: 58) }
        #expect(asked.first?.size == open)
        let shrunk = try #require(asked.last)
        #expect(shrunk.size == CGSize(width: 210, height: 58))
        #expect(shrunk.at - closing >= .milliseconds(400))
        close(main)
    }

    @Test func reduceMotionResizesAtOnce() async throws {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        var asked: [CGSize] = []
        let capsule = WalyCapsule(controller: waly, room: CGSize(width: 676, height: 476), resize: { asked.append($0) })
        let main = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 500, height: 400), styleMask: [.titled],
                            backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        main.contentView = NSHostingView(rootView: capsule.environment(\._accessibilityReduceMotion, true))
        main.orderFrontRegardless()
        try await wait(400)
        await waly.expandChat()
        try await wait(400)
        asked = []
        waly.collapse()
        try await wait(200)
        #expect(asked == [CGSize(width: 210, height: 58)])
        close(main)
    }

    @Test func theMicrophoneStopsBeforeACircleIsCaptured() async throws {
        let listener = MicListener()
        listener.heard = "Make this bigger"
        let waly = WalyController(listener: listener, cursor: { _ in })
        var captured = false
        waly.resolveStroke = { _ in
            try? await Task.sleep(for: .milliseconds(600))
            captured = true
            return nil
        }
        waly.tap()
        await waly.settle()
        listener.transcript = listener.heard
        waly.beginStroke(at: .zero)
        waly.extendStroke(to: CGPoint(x: 30, y: 30))
        waly.endStroke()
        let stopping = Task { await waly.keepListeningAsDraft() }
        try await until { !listener.on }
        #expect(!listener.on)
        #expect(!captured)
        await stopping.value
        #expect(captured)
        #expect(waly.draft == "Make this bigger")
        #expect(waly.draftStrokes.count == 1)
    }

    @Test func returningWhileTheMicrophoneClosesListensAgain() async throws {
        let listener = MicListener()
        listener.startDelay = 100
        listener.stopDelay = 300
        let waly = WalyController(listener: listener, cursor: { _ in })
        waly.tap()
        waly.applicationResignedActive()
        try await wait(200) // the start has finished, and the close it asked for has not
        #expect(!listener.on)
        waly.applicationBecameActive()
        try await until { waly.state == .listening }
        #expect(waly.state == .listening)
        #expect(listener.on)
        waly.cancel()
    }

    private func stream(_ messages: [(id: String, orion: Bool, text: String, to: String?)], busy: Bool) -> StreamSnapshot? {
        StreamSnapshot.decode([
            "roomId": "r", "projectId": "p", "currentUserName": "Me", "orionBusy": busy, "send": ["canSend": true],
            "messages": messages.enumerated().map { index, message in
                var row: [String: Any] = [
                    "id": message.id, "authorName": message.orion ? "Orion" : "Me",
                    "authorKind": message.orion ? "orion" : "human", "text": message.text,
                    "createdAt": "2026-11-27T10:00:\(String(format: "%02d", index))Z", "delivery": "sent",
                ]
                if let to = message.to { row["replyToId"] = to }
                return row
            },
            "stars": [[String: Any]](),
        ])
    }

    @Test(arguments: [true, false])
    func twoChatRequestsShowEachAnswerOnce(linked: Bool) async {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        waly.onSend = { [weak waly] text, _ in
            guard let waly else { return }
            let session = waly.session
            waly.showChatWork(session: session, request: text)
            waly.applyOwned(.working, session: session)
            waly.track(knownMessageIDs: text == "Footer" ? ["m1"] : [], session: session)
        }
        await waly.expandChat()
        waly.draft = "Hero"
        waly.sendDraft()
        await waly.settle()
        waly.observe(stream([("m1", false, "Hero", nil)], busy: true))
        waly.draft = "Footer"
        waly.sendDraft()
        await waly.settle()
        let asked: [(id: String, orion: Bool, text: String, to: String?)] = [("m1", false, "Hero", nil), ("m2", false, "Footer", nil)]
        let first = asked + [("a1", true, "Hero is done.", linked ? "m1" : nil)]
        let both = first + [("a2", true, "Footer is done.", linked ? "m2" : nil)]
        waly.observe(stream(asked, busy: true))
        waly.observe(stream(first, busy: true))
        waly.observe(stream(both, busy: false))
        waly.observe(stream(both, busy: false))
        #expect(waly.messages.map(\.text) == ["Hero", "Footer", "Hero is done.", "Footer is done."])
        #expect(WalyWorkItem.items(waly.jobs).isEmpty)
        #expect(!waly.isAwaitingReply)
    }

    @Test func resizingKeepsTheCapsuleAndSmallWindowsHoldIt() async throws {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        let main = stage(waly)
        try await wait(300)
        await waly.expandChat()
        waly.draft = "half a thought"
        try await wait(600)
        let capsule = try panel(main)
        let view = try #require(capsule.contentView)
        for step in 0..<10 {
            main.setContentSize(CGSize(width: 700 - CGFloat(step) * 40, height: 500))
            try await wait(20)
            #expect(capsule.contentView === view)
        }
        for size in [CGSize(width: 480, height: 320), CGSize(width: 320, height: 240), CGSize(width: 260, height: 180)] {
            for n in 0..<4 { waly.note("Line \(n) of a longer conversation that has to scroll.") }
            main.setContentSize(size)
            try await wait(900)
            #expect(main.frame.contains(capsule.frame), "\(size) \(capsule.frame)")
        }
        waly.cancelAll()
        close(main)
    }

    @Test func escapeLeavesACompositionAloneAndCommandEClosesTheChat() async throws {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        let main = stage(waly)
        try await wait(300)
        let capsule = try panel(main)
        try key(14, .command, in: capsule)
        try await until { waly.chatOpen }
        #expect(waly.chatOpen)
        try await wait(300)

        let composing = NSTextView(frame: .zero)
        capsule.contentView?.addSubview(composing)
        capsule.makeFirstResponder(composing)
        composing.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0),
                                replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(composing.hasMarkedText())
        try key(53, in: capsule)
        try await wait(100)
        #expect(waly.chatOpen)
        composing.removeFromSuperview()

        try key(14, .command, in: capsule)
        try await until { !waly.chatOpen }
        #expect(!waly.chatOpen)
        waly.cancelAll()
        close(main)
    }

    @Test func aChosenAnswerBecomesTheOwnersMessage() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WorkspaceModel(projectID: "p", docStore: WorkspaceDocStore(root: root))
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        var chosen: [String] = []
        var question = WorkspaceModel.WalyQuestion(message: "Which page should I change?", button: "Home",
                                                   decline: "Pricing", accept: { _ in chosen.append("Home") },
                                                   answer: { _ in chosen.append("Pricing") })
        question.others = [(title: "Checkout", choose: { _ in chosen.append("Checkout") })]
        WorkspaceScreen.offer(question, model: model, waly: waly, session: waly.session)
        let prompt = try #require(waly.prompt)
        #expect(prompt.answers.map(\.title) == ["Home", "Pricing", "Checkout"])

        prompt.answers[2].choose()
        await waly.settle()
        #expect(chosen == ["Checkout"])
        #expect(waly.prompt == nil)
        #expect(waly.messages.map(\.text) == ["Which page should I change?", "Checkout"])
        #expect(waly.messages.map(\.fromUser) == [false, true])
    }

    @Test(arguments: ["", "Move it"], [0, 8])
    func typingAfterOpeningTheChatAddsToTheDraft(draft: String, turns: Int) async throws {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        let main = stage(waly)
        try await wait(300)
        waly.draft = draft
        for n in 0..<turns { waly.note("Reply \(n)") }
        await waly.expandChat()
        let capsule = try panel(main)
        try await until { capsule.firstResponder is NSTextView }
        try await wait(300)
        for (character, code) in [("h", UInt16(4)), ("i", 34)] {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: capsule.windowNumber, context: nil,
                                                      characters: character, charactersIgnoringModifiers: character,
                                                      isARepeat: false, keyCode: code))
            capsule.sendEvent(event)
        }
        try await until { waly.draft.hasSuffix("hi") }
        #expect(waly.draft == draft + "hi")
        waly.cancelAll()
        close(main)
    }

    /// The scroll view in the capsule that has more than it can show.
    private func overflowing(_ view: NSView) -> NSScrollView? {
        for child in view.subviews {
            if let found = overflowing(child) { return found }
        }
        guard let scroll = view as? NSScrollView,
              (scroll.documentView?.frame.height ?? 0) > scroll.contentView.bounds.height + 1 else { return nil }
        return scroll
    }

    /// The brightest pixel in a band of the scroll view, counted in points from its top or bottom edge.
    private func brightest(_ capsule: WalyPanelAnchor.Panel, _ scroll: NSScrollView,
                           _ band: ClosedRange<CGFloat>, fromTop: Bool) throws -> CGFloat {
        let view = try #require(capsule.contentView)
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let frame = scroll.convert(scroll.bounds, to: nil)
        let scale = CGFloat(rep.pixelsHigh) / view.bounds.height
        // The window counts up from the bottom; the picture counts down from the top.
        let edge = view.bounds.height - (fromTop ? frame.maxY : frame.minY)
        var best: CGFloat = 0
        for step in Int(band.lowerBound * scale)...Int(band.upperBound * scale) {
            let y = Int(edge * scale) + (fromTop ? step : -step)
            for x in Int(frame.minX * scale)..<Int(frame.maxX * scale) {
                best = max(best, rep.colorAt(x: x, y: y)?.brightnessComponent ?? 0)
            }
        }
        return best
    }

    private func scroll(_ view: NSScrollView, toEnd: Bool) async throws {
        let document = try #require(view.documentView)
        let bottom = max(0, document.frame.height - view.contentView.bounds.height)
        view.contentView.scroll(to: CGPoint(x: 0, y: toEnd == document.isFlipped ? bottom : 0))
        view.reflectScrolledClipView(view.contentView)
        try await wait(300)
    }

    @Test func anEdgeFadesOnlyWhileThereIsMorePastIt() async throws {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        for _ in 0..<14 {
            waly.noteAnswer("MMMMMMMM")
            waly.note("MMMMMMMM")
        }
        let main = stage(waly)
        try await wait(300)
        await waly.expandChat()
        try await wait(1200)
        let capsule = try panel(main)
        let historyView = try #require(capsule.contentView)
        let history = try #require(overflowing(historyView))

        try await scroll(history, toEnd: false)
        #expect(try brightest(capsule, history, 11...16, fromTop: true) > 0.85) // the first message
        #expect(try brightest(capsule, history, 4...9, fromTop: false) < 0.6)
        try await scroll(history, toEnd: true)
        #expect(try brightest(capsule, history, 11...16, fromTop: true) < 0.85)
        #expect(try brightest(capsule, history, 12...17, fromTop: false) > 0.85) // the last one, inside its bubble
        waly.cancelAll()
        close(main)
    }

    @Test func theLastLineOfALongQuestionIsClear() async throws {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        let main = stage(waly)
        try await wait(300)
        waly.say(.init(text: String(repeating: "I found this text in several places. ", count: 14) + "MMMMMMMM?",
                       style: .bubble))
        try await wait(1200)
        let capsule = try panel(main)
        let questionView = try #require(capsule.contentView)
        let question = try #require(overflowing(questionView))
        try await scroll(question, toEnd: false)
        #expect(try brightest(capsule, question, 4...9, fromTop: false) < 0.6)
        try await scroll(question, toEnd: true)
        #expect(try brightest(capsule, question, 4...9, fromTop: false) > 0.85)
        waly.cancelAll()
        close(main)
    }

    /// Only three jobs are listed at once. The others' answers still reach the chat.
    @Test func fiveChatRequestsShowEveryAnswer() async {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        var sent: Set<String> = []
        waly.onSend = { [weak waly] text, _ in
            guard let waly else { return }
            let session = waly.session
            waly.showChatWork(session: session, request: text)
            waly.applyOwned(.working, session: session)
            waly.track(knownMessageIDs: sent, session: session)
        }
        await waly.expandChat()
        var log: [(id: String, orion: Bool, text: String, to: String?)] = []
        for n in 1...5 {
            waly.draft = "Ask \(n)"
            waly.sendDraft()
            await waly.settle()
            log.append(("m\(n)", false, "Ask \(n)", nil))
            sent.insert("m\(n)")
            waly.observe(stream(log, busy: true))
        }
        for n in 1...5 {
            log.append(("a\(n)", true, "Answer \(n).", "m\(n)"))
            waly.observe(stream(log, busy: n < 5))
        }
        waly.observe(stream(log, busy: false))
        #expect(waly.messages.filter { !$0.fromUser }.map(\.text) == (1...5).map { "Answer \($0)." })
        #expect(!waly.isAwaitingReply)
        waly.cancelAll()
    }

    @Test func aLongReplyGrowsAsItTypesAndScrollsAlong() async throws {
        let waly = WalyController(listener: MicListener(), cursor: { _ in })
        let main = stage(waly)
        try await wait(300)
        waly.say(.init(text: String(repeating: "I looked at the pricing page again. ", count: 14), style: .bubble))
        try await wait(700)
        let capsule = try panel(main)
        let early = capsule.frame.height
        #expect(early < WalyCapsuleLayout.header + 80) // a line or two, not the box it will need
        let view = try #require(capsule.contentView)
        for _ in 0..<300 where overflowing(view) == nil { try await wait(100) }
        try await wait(2000) // a few more lines type in past the edge
        let reply = try #require(overflowing(view))
        let document = try #require(reply.documentView)
        #expect(capsule.frame.height > early + 60)
        #expect(abs(reply.contentView.bounds.maxY - document.frame.height) < 2)
        waly.cancelAll()
        close(main)
    }
}
