import AppKit
import Observation
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

@MainActor @Observable
private final class SlowListener: WalyListening {
    var transcript = ""
    var isPreparing = false
    var heard = ""
    var started = 0
    var stopped = 0
    var cancelled = 0
    func start() async throws(WalyListenerFailure) { started += 1; transcript = "" }
    func stop() async -> String {
        stopped += 1
        try? await Task.sleep(for: .milliseconds(250))
        return heard
    }
    func cancel() { cancelled += 1 }
}

@MainActor
@Suite(.serialized)
struct WalyRound2RegressionTests {
    private func listening(_ words: String) async -> (WalyController, SlowListener) {
        let listener = SlowListener()
        let waly = WalyController(listener: listener, cursor: { _ in })
        waly.tap()
        await waly.settle()
        listener.transcript = words
        listener.heard = words
        return (waly, listener)
    }

    private func stream(_ messages: [(String, Bool, String)], busy: Bool = false, star: String? = nil, source: String = "") -> StreamSnapshot? {
        StreamSnapshot.decode([
            "roomId": "r", "projectId": "p", "currentUserName": "Me", "orionBusy": busy, "send": ["canSend": true],
            "messages": messages.enumerated().map { index, message in
                ["id": message.0, "authorName": message.1 ? "Orion" : "Me", "authorKind": message.1 ? "orion" : "human",
                 "text": message.2, "createdAt": "2026-11-27T10:00:\(String(format: "%02d", index))Z", "delivery": "sent"]
            },
            "stars": star.map { [["id": "s", "sourceMessageId": source, "followupMessageIds": [String](), "status": $0,
                                  "title": "Hero", "createdAt": "2026-11-27T10:00:01Z"] as [String: Any]] } ?? [[String: Any]](),
        ])
    }

    @Test func stopThenStopOrExpandDoesNotDoubleTheDraft() async throws {
        do {
            let (waly, listener) = await listening("Move the headline up")
            let first = Task { await waly.keepListeningAsDraft() }
            try await Task.sleep(for: .milliseconds(80))
            #expect(waly.finishing)
            let second = Task { await waly.keepListeningAsDraft() }
            await first.value
            await second.value
            #expect(waly.draft == "Move the headline up")
            #expect(listener.stopped == 1)
        }
        do {
            let (waly, listener) = await listening("Move the headline up")
            let first = Task { await waly.keepListeningAsDraft() }
            try await Task.sleep(for: .milliseconds(80))
            await waly.expandChat()
            await first.value
            #expect(waly.draft == "Move the headline up")
            #expect(waly.chatOpen)
            #expect(listener.stopped == 1)
        }
    }

    @Test func stopThenSendSendsOnceAndClearsTheDraft() async throws {
        let (waly, listener) = await listening("Move the headline up")
        var sent: [String] = []
        waly.onSend = { text, _ in sent.append(text) }
        let first = Task { await waly.keepListeningAsDraft() }
        try await Task.sleep(for: .milliseconds(80))
        waly.tap()
        await first.value
        await waly.settle()
        #expect(sent == ["Move the headline up"])
        #expect(waly.draft.isEmpty)
        #expect(listener.stopped == 1)
    }

    @Test func twoChatRequestsBothLeaveTheList() async throws {
        let waly = WalyController(listener: SlowListener(), cursor: { _ in })
        waly.onSend = { [weak waly] text, _ in
            guard let waly else { return }
            let session = waly.session
            waly.endJob(session: session)
            waly.showChatWork(session: session, request: text)
            waly.applyOwned(.working, session: session)
            waly.track(knownMessageIDs: Set(waly.session > 1 ? ["me1"] : []), session: session)
        }
        await waly.expandChat()
        waly.draft = "Rework the hero"
        waly.sendDraft()
        await waly.settle()
        waly.observe(stream([("me1", false, "hero")], busy: true))
        waly.draft = "Rework the footer"
        waly.sendDraft()
        await waly.settle()
        waly.observe(stream([("me1", false, "hero"), ("me2", false, "footer")], busy: true))
        waly.observe(stream([("me1", false, "hero"), ("a1", true, "Done with the hero."),
                             ("me2", false, "footer"), ("a2", true, "Done with the footer.")]))
        waly.observe(stream([("me1", false, "hero"), ("a1", true, "Done with the hero."),
                             ("me2", false, "footer"), ("a2", true, "Done with the footer.")]))
        try await Task.sleep(for: .seconds(2.3))
        #expect(!waly.isAwaitingReply)
        #expect(WalyWorkItem.items(waly.jobs).isEmpty)
    }

    @Test func aQuestionPausesTheJobAndResumePutsItBack() {
        let ask = WalyController(listener: SlowListener(), cursor: { _ in })
        ask.apply(.tap)
        ask.apply(.tap)
        ask.showChatWork(session: ask.session, request: "Rework the hero")
        ask.track(knownMessageIDs: [], session: ask.session)
        ask.observe(stream([("me", false, "hero")], star: "working", source: "me"))
        ask.observe(stream([("me", false, "hero"), ("q", true, "Which colour?")], star: "needs_you", source: "me"))
        #expect(WalyWorkItem.items(ask.jobs).isEmpty)
        ask.observe(stream([("me", false, "hero"), ("q", true, "Which colour?"), ("me3", false, "blue")],
                           star: "working", source: "me"))
        #expect(WalyWorkItem.items(ask.jobs).count == 1)
    }

    @Test func aBackgroundQuestionShowsInTheChatAndStaleButtonsClear() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WorkspaceModel(projectID: "p", docStore: WorkspaceDocStore(root: root))
        let waly = WalyController(listener: SlowListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        let asker = waly.session
        waly.tap()
        await waly.settle()
        WorkspaceScreen.offer(.init(message: "Open the live site?", button: "Yes", accept: { _ in }, answer: { _ in }),
                              model: model, waly: waly, session: asker)
        await waly.keepListeningAsDraft()
        WorkspaceScreen.presentPendingQuestion(model: model, waly: waly, state: waly.state)
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.walyQuestion != nil)
        #expect(waly.prompt != nil)
        #expect(waly.messages.contains { $0.text.contains("live site") })
        #expect(waly.chatOpen)

        let other = WalyController(listener: SlowListener(), cursor: { _ in })
        other.onSend = { _, _ in
            model.walyQuestion = nil
            other.clearPrompt()
        }
        other.apply(.tap)
        other.apply(.tap)
        model.walyQuestion = nil
        other.clearPrompt()
        let before = other.focusRequest
        WorkspaceScreen.offer(.init(message: "Design a screen?", button: "Yes", accept: { _ in }, answer: { _ in }),
                              model: model, waly: other, session: other.session)
        try await Task.sleep(for: .milliseconds(50))
        #expect(other.chatOpen)
        #expect(other.focusRequest == before)
        other.draft = "No, change the footer"
        other.sendDraft()
        await other.settle()
        #expect(model.walyQuestion == nil)
        #expect(other.prompt == nil)
        other.prompt = .init(message: "Old", acceptTitle: "Yes", declineTitle: "No", accept: {}, decline: {})
        other.cancel()
        #expect(other.prompt == nil)
        other.beginSetup { _ in }
        other.prompt = .init(message: "Old", acceptTitle: "Yes", declineTitle: "No", accept: {}, decline: {})
        other.tap()
        // A question that is showing stays while the owner speaks their answer.
        #expect(other.prompt != nil)
    }

    @Test func circlesStayOnTheRequestThatDrewThem() async throws {
        func circle(_ name: String) -> WalyCapturedCircle {
            .init(circle: WalyCircle(tool: .canvas, detail: name, screenID: name, screenIDs: [name]),
                  png: nil, things: [], taskID: nil, live: false, pageID: nil)
        }
        let waly = WalyController(listener: SlowListener(), cursor: { _ in })
        waly.resolveStroke = { stroke in
            let slow = stroke[0].x < 50
            try? await Task.sleep(for: .milliseconds(slow ? 300 : 50))
            return circle(slow ? "first" : "second")
        }
        func draw(_ x: CGFloat) {
            waly.beginStroke(at: CGPoint(x: x, y: 0))
            waly.extendStroke(to: CGPoint(x: x + 20, y: 20))
            waly.endStroke()
        }
        waly.tap()
        await waly.settle()
        draw(0)
        draw(100)
        await waly.waitForCircles()
        #expect(waly.drawnCircles.map { $0.circle.detail ?? "" } == ["first", "second"])
        waly.cancel()
        waly.tap()
        await waly.settle()
        draw(0)
        waly.cancel()
        waly.tap()
        await waly.settle()
        try await Task.sleep(for: .milliseconds(400))
        #expect(waly.drawnCircles.isEmpty)
        waly.cancel()

        let silent = SlowListener()
        let quiet = WalyController(listener: silent, cursor: { _ in })
        quiet.resolveStroke = { _ in circle("headline") }
        quiet.tap()
        await quiet.settle()
        quiet.beginStroke(at: .zero)
        quiet.extendStroke(to: CGPoint(x: 20, y: 20))
        quiet.endStroke()
        await quiet.keepListeningAsDraft()
        await quiet.expandChat()
        quiet.collapse()
        await quiet.expandChat()
        quiet.draft = "What is on the pricing page?"
        #expect(quiet.draftCircles.isEmpty)
    }

    @Test func expandAndListHaveShortcutsAndRepliesScroll() {
        #expect(WalyCapsuleKeys.command(keyCode: 14, modifiers: .command, editing: false, marked: false) == .expand)
        #expect(WalyCapsuleKeys.command(keyCode: 37, modifiers: .command, editing: true, marked: false) == .list)
        #expect(WalyCapsuleLayout.replyHeight == 120)
    }

    @Test func switchingAwayKeepsTheDraftAndDoesNotResumeListening() async throws {
        let (waly, listener) = await listening("Move the headline up")
        waly.beginStroke(at: .zero)
        waly.extendStroke(to: CGPoint(x: 20, y: 20))
        waly.endStroke()
        waly.applicationResignedActive()
        try await Task.sleep(for: .milliseconds(400))
        #expect(waly.draft == "Move the headline up")
        #expect(waly.draftStrokes.count == 1)
        #expect(!waly.state.isListening)
        #expect(listener.cancelled == 0)
        waly.applicationBecameActive()
        #expect(!waly.state.isListening)
        #expect(waly.draft == "Move the headline up")
    }

    @Test func preparingClosesTheMicIfOrionStaysInactive() async throws {
        let listener = FakeListener()
        listener.holdStart = true
        let waly = WalyController(listener: listener, cursor: { _ in })
        waly.tap()
        try await Task.sleep(for: .milliseconds(50))
        #expect(waly.state == .summoned)
        waly.applicationResignedActive()
        listener.release()
        await waly.settle()
        #expect(listener.stopped >= 1)
        try await Task.sleep(for: .seconds(1.2))
        #expect(!waly.state.isListening)
        #expect(listener.cancelled >= 1 || listener.stopped >= 1)
    }

    @Test func sentWorkKeepsRunningWhenOrionGoesInactive() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.beginJob(session: 7, title: "Hero", tool: "chat", targets: [], progress: "Working…")
        waly.applicationResignedActive()
        #expect(WalyWorkItem.items(waly.jobs).map(\.title) == ["Hero"])
        waly.applicationBecameActive()
        #expect(WalyWorkItem.items(waly.jobs).map(\.title) == ["Hero"])
    }

    @Test func theCapsuleHidesWhenOrionIsInactiveAndStaysInsideTheWindow() async throws {
        final class Flag: @unchecked Sendable { var value = true }
        let active = Flag()
        let main = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 500, height: 300),
                            styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { active.value }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(500))
        let panel = try #require(NSApplication.shared.windows.first { $0 is WalyPanelAnchor.Panel && $0.isVisible } as? WalyPanelAnchor.Panel)
        #expect(panel.level == .normal)
        #expect(!panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(main.frame.contains(panel.frame))
        #expect(panel.parent === main)

        active.value = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!panel.isVisible)

        await waly.expandChat()
        let before = waly.focusRequest
        active.value = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await Task.sleep(for: .milliseconds(200))
        #expect(panel.isVisible)
        #expect(waly.chatOpen)
        #expect(waly.focusRequest == before)
        #expect(!panel.isKeyWindow)

        main.setFrame(CGRect(x: 80, y: 40, width: 420, height: 280), display: true)
        try await Task.sleep(for: .milliseconds(150))
        #expect(main.frame.contains(panel.frame))
        main.contentView = NSView()
        main.close()
    }

    @Test func aRebuiltPanelDoesNotTakeTheKeyboard() async throws {
        let main = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 500, height: 300),
                            styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        await waly.expandChat()
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(400))
        let first = try #require(NSApplication.shared.windows.first { $0 is WalyPanelAnchor.Panel && $0.isVisible } as? WalyPanelAnchor.Panel)
        let served = first.servedFocusForTests
        main.contentView = NSView()
        try await Task.sleep(for: .milliseconds(100))
        let rebuiltHost = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        rebuiltHost.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        main.contentView?.addSubview(rebuiltHost)
        try await Task.sleep(for: .milliseconds(400))
        let rebuilt = try #require(NSApplication.shared.windows.last { $0 is WalyPanelAnchor.Panel && $0.isVisible } as? WalyPanelAnchor.Panel)
        #expect(rebuilt.servedFocusForTests == waly.focusRequest)
        #expect(rebuilt.servedFocusForTests == served)
        #expect(!rebuilt.isKeyWindow)
        main.contentView = NSView()
        main.close()
    }

    @Test func openingKeepsTheTopEdgeAndDoesNotClipTheWorkingCapsule() async throws {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.draft = "Move the headline up"
        let main = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 400, height: 200),
                            styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(500))
        let panel = try #require(NSApplication.shared.windows.last { $0 is WalyPanelAnchor.Panel && $0.isVisible })
        let idleTop = panel.frame.maxY
        await waly.expandChat()
        try await Task.sleep(for: .milliseconds(80))
        #expect(panel.frame.height > 80)
        #expect(abs(panel.frame.maxY - idleTop) < 3)
        waly.collapse()
        waly.apply(.tap)
        waly.apply(.tap)
        waly.apply(.working)
        waly.beginJob(session: 0, title: "Home page", tool: "edit_screen", targets: [], progress: "Editing")
        try await Task.sleep(for: .milliseconds(400))
        #expect(panel.frame.height >= 90)
        #expect(panel.frame.width >= 200)
        main.contentView = NSView()
        main.close()
    }
}
