import AppKit
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

@MainActor
@Suite(.serialized)
struct WalyCapsuleReviewTests {
    private func stream(_ messages: [(String, Bool, String)], busy: Bool = false) -> StreamSnapshot? {
        StreamSnapshot.decode([
            "roomId": "r", "projectId": "p", "currentUserName": "Me", "orionBusy": busy,
            "send": ["canSend": true],
            "messages": messages.enumerated().map { index, message in
                ["id": message.0, "authorName": message.1 ? "Orion" : "Me",
                 "authorKind": message.1 ? "orion" : "human", "text": message.2,
                 "createdAt": "2026-11-27T10:00:\(String(format: "%02d", index))Z", "delivery": "sent"]
            },
            "stars": [[String: Any]](),
        ])
    }

    @Test func stopKeepsTheWordsAsADraftAndSendFinishesSpeech() async {
        let listener = FakeListener()
        listener.heard = "Move the headline up and make it blue"
        let waly = WalyController(listener: listener, cursor: { _ in })
        var sent: [String] = []
        waly.onSend = { text, _ in sent.append(text) }
        waly.tap()
        await waly.settle()
        listener.transcript = "Move the headline up"
        await waly.keepListeningAsDraft()
        #expect(sent.isEmpty)
        #expect(waly.draft == "Move the headline up and make it blue")
        #expect(listener.stopped == 1)
        #expect(listener.cancelled == 0)
        #expect(!waly.state.isListening)

        let again = WalyController(listener: listener, cursor: { _ in })
        again.onSend = { text, _ in sent.append(text) }
        again.tap()
        await again.settle()
        listener.transcript = "Make it blue"
        listener.heard = "Make it blue"
        again.tap()
        await again.settle()
        #expect(sent == ["Make it blue"])
        #expect(WalyCapsuleLayout.Transcript("Make it blue", available: 1000).width >= 250)
    }

    @Test func aFinishedRequestClosesItsOwnJob() async {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.onSend = { [weak waly] _, _ in
            guard let waly else { return }
            let session = waly.session
            waly.beginJob(session: session, title: "Question", tool: "chat", targets: [], progress: "Working…")
            waly.applyOwned(.working, session: session)
            waly.track(knownMessageIDs: [], session: session)
        }
        for round in 1...3 {
            await waly.expandChat()
            waly.draft = "Question \(round)"
            waly.sendDraft()
            await waly.settle()
            waly.collapse()
            waly.observe(stream([("me\(round)", false, "hi"), ("a\(round)", true, "Done. I changed the hero.")]))
            #expect(WalyWorkItem.items(waly.jobs).isEmpty)
        }
        #expect(waly.beginJob(session: 99, title: "New", tool: "draw", targets: [], progress: ""))
    }

    @Test func cancelStuckAndRoomChangeCloseTheJob() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        let session = waly.session
        waly.beginJob(session: session, title: "Hero", tool: "chat", targets: [], progress: "Working…")
        waly.track(knownMessageIDs: [], session: session)
        waly.observe(stream([("me", false, "hi")]))
        waly.cancel()
        #expect(WalyWorkItem.items(waly.jobs).isEmpty)

        waly.apply(.tap)
        waly.apply(.tap)
        let stuck = waly.session
        waly.beginJob(session: stuck, title: "Hero", tool: "chat", targets: [], progress: "Working…")
        waly.track(knownMessageIDs: [], session: stuck)
        waly.observe(StreamSnapshot.decode([
            "roomId": "r", "projectId": "p", "currentUserName": "Me", "orionBusy": false,
            "send": ["canSend": true],
            "messages": [
                ["id": "me", "authorName": "Me", "authorKind": "human", "text": "hi",
                 "createdAt": "2026-11-27T10:00:00Z", "delivery": "sent"],
            ],
            "stars": [[
                "id": "s", "sourceMessageId": "me", "followupMessageIds": [String](),
                "status": "stuck", "title": "Hero", "createdAt": "2026-11-27T10:00:01Z",
            ]],
        ]))
        #expect(WalyWorkItem.items(waly.jobs).isEmpty)

        waly.apply(.tap)
        waly.apply(.tap)
        let moved = waly.session
        waly.beginJob(session: moved, title: "Hero", tool: "chat", targets: [], progress: "Working…")
        waly.track(knownMessageIDs: [], session: moved)
        waly.observe(stream([("me2", false, "hi")]))
        waly.observe(StreamSnapshot.decode([
            "roomId": "other", "projectId": "p", "currentUserName": "Me", "orionBusy": false,
            "send": ["canSend": true], "messages": [[String: Any]](), "stars": [[String: Any]](),
        ]))
        #expect(WalyWorkItem.items(waly.jobs).isEmpty)
    }

    @Test func waitingForTheOwnerDoesNotLeaveTheJobRunning() {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WorkspaceModel(projectID: "p", docStore: WorkspaceDocStore(root: root))
        model.developmentSetup = .siteNotRunning
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        waly.beginPlanning(session: waly.session, request: "Show my site")
        waly.apply(.needsYou)
        WalyAgent.report([WalyStepRecord(tool: "show_site", ok: true, detail: "The site isn't running yet.")],
                         session: waly.session, model: model, waly: waly)
        #expect(WalyWorkItem.items(waly.jobs).isEmpty)
    }

    @Test func aChatFallbackStaysVisibleAsAnItem() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)
        let session = waly.session
        waly.beginPlanning(session: session, request: "Rework the hero")
        waly.endJob(session: session)
        waly.showChatWork(session: session, request: "Rework the hero")
        #expect(WalyWorkItem.items(waly.jobs).map(\.title) == [WalyJobs.planningTitle(for: "Rework the hero")])
        waly.track(knownMessageIDs: [], session: session)
        waly.observe(stream([("me", false, "Rework the hero"), ("a", true, "Done. I changed the hero.")]))
        #expect(WalyWorkItem.items(waly.jobs).isEmpty)
    }

    @Test func repliesStayVisibleWhileWorkIsRunning() {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.beginJob(session: 50, title: "Checkout", tool: "design_flow", targets: [], progress: "Screen 1")
        let long = "I can't hear you yet. Turn on the microphone for Orion in System Settings → Privacy & Security → Microphone."
        waly.say(.init(text: long, style: .bubble))
        let mode = WalyCapsuleLayout(state: waly.state, chat: waly.chatOpen, list: waly.listOpen,
                                     hasItems: !WalyWorkItem.items(waly.jobs).isEmpty)
        #expect(mode == .working)
        #expect(waly.reply?.text == long)
        #expect(WalyCapsuleLayout.showsReply(mode: mode, chatOpen: false, hasReply: true))
        #expect(WalyCapsuleLayout.showsReply(mode: .idle, chatOpen: false, hasReply: true))
    }

    @Test func expandWaitsForSpeechToFinish() async {
        let listener = FakeListener()
        listener.heard = "Move the headline up and make it blue"
        let waly = WalyController(listener: listener, cursor: { _ in })
        waly.tap()
        await waly.settle()
        listener.transcript = "Move the headline up"
        await waly.expandChat()
        #expect(listener.stopped == 1)
        #expect(listener.cancelled == 0)
        #expect(waly.draft == "Move the headline up and make it blue")
        #expect(waly.chatOpen)
    }

    @Test func deletingTheDraftDropsItsCircles() async {
        let listener = FakeListener()
        let waly = WalyController(listener: listener, cursor: { _ in })
        var circles = 0
        waly.onSend = { _, strokes in circles = strokes.count }
        waly.tap()
        await waly.settle()
        listener.transcript = "Move this"
        listener.heard = "Move this"
        waly.beginStroke(at: .zero)
        waly.extendStroke(to: CGPoint(x: 20, y: 20))
        waly.endStroke()
        await waly.expandChat()
        #expect(!waly.draft.isEmpty)
        waly.draft = ""
        waly.collapse()
        await waly.expandChat()
        waly.draft = "What is on the pricing page?"
        waly.sendDraft()
        await waly.settle()
        #expect(circles == 0)
    }

    @Test func aCircleIsResolvedWhenItIsDrawn() async {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        var resolutions = 0
        waly.resolveStroke = { _ in
            resolutions += 1
            return WalyCapturedCircle(circle: WalyCircle(tool: .canvas, detail: "headline", screenID: "home", screenIDs: ["home"]),
                                      png: nil, things: [], taskID: nil, live: false, pageID: nil)
        }
        waly.apply(.tap)
        waly.apply(.ready)
        waly.beginStroke(at: .zero)
        waly.extendStroke(to: CGPoint(x: 20, y: 20))
        waly.endStroke()
        await waly.waitForCircles()
        #expect(resolutions == 1)
        #expect(waly.drawnCircles.map(\.circle.detail) == ["headline"])
    }

    @Test func aQuestionOpensInTheChatWithoutASecondBloom() async {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.say(.init(text: "That part is built by code, so it can't be moved here.", style: .bubble))
        waly.note("Open the live site on Canvas?")
        waly.prompt = .init(message: "Open the live site on Canvas?", acceptTitle: "Show the site on Canvas",
                            declineTitle: "Just answer", accept: {}, decline: {})
        await waly.expandChat()
        #expect(waly.reply?.text == "That part is built by code, so it can't be moved here.")
        #expect(waly.chatOpen)
        #expect(waly.prompt?.message == "Open the live site on Canvas?")
        #expect(waly.messages.map(\.text).contains("Open the live site on Canvas?"))
        #expect(!WorkspaceScreen.showsActionLayer(stagedLink: false, developmentSetup: false,
                                                  websiteBuild: false, docUndo: false))
        #expect(WorkspaceScreen.showsActionLayer(stagedLink: true, developmentSetup: false,
                                                 websiteBuild: false, docUndo: false))
    }

    @Test func idleBloomPausesAndWorkingBloomDoesNot() {
        #expect(WalyCapsuleLayout.pausesBloom(state: .resting, busy: false))
        #expect(!WalyCapsuleLayout.pausesBloom(state: .resting, busy: true))
        #expect(!WalyCapsuleLayout.pausesBloom(state: .listening, busy: false))
        #expect(!WalyCapsuleLayout.pausesBloom(state: .working, busy: true))
    }

    @Test func accessibilityKeepsStatusAndDropdownState() {
        #expect(Bloom.Expression.idle.label == "Waly")
        #expect(Bloom.Expression.listening.label == "Waly is listening")
        #expect(Bloom.Expression.error.label == "Waly encountered a problem")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.beginJob(session: 1, title: "Home", tool: "edit_screen", targets: [], progress: "Editing")
        #expect(!waly.listOpen)
        waly.listOpen = true
        waly.requestListFocus()
        #expect(waly.listOpen)
        #expect(waly.focusRequest == 1)
    }

    @Test func markedEscapeDoesNotCloseTheChat() {
        #expect(WalyCapsuleKeys.command(keyCode: 53, modifiers: [], editing: true, marked: true) == nil)
        #expect(WalyCapsuleKeys.command(keyCode: 53, modifiers: [], editing: true, marked: false) == .collapse)
    }

    @Test func theRealPanelKeepsItsPlaceAndDoesNotStealFocus() async throws {
        let main = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 600, height: 400),
                            styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let field = NSTextField(frame: CGRect(x: 20, y: 20, width: 200, height: 24))
        main.contentView?.addSubview(field)
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 300, width: 10, height: 10)
        main.contentView?.addSubview(host)
        main.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(500))
        let panel = try #require(NSApplication.shared.windows.first { $0 is WalyPanelAnchor.Panel && $0.isVisible } as? WalyPanelAnchor.Panel)
        let idle = panel.frame
        #expect(idle.height < 80)
        #expect(panel.contentView != nil)

        await waly.expandChat()
        var heights: [CGFloat] = []
        var tops: [CGFloat] = []
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(50))
            heights.append(panel.frame.height)
            tops.append(panel.frame.maxY)
            if panel.frame.height > idle.height + 20 { break }
        }
        #expect(waly.chatOpen)
        #expect(panel.frame.height > idle.height)
        #expect(tops.allSatisfy { abs($0 - idle.maxY) < 2 })
        #expect(heights.first ?? 0 >= idle.height)
        #expect(panel.canBecomeKey)

        let served = panel.servedFocusForTests
        main.makeKey()
        main.makeFirstResponder(field)
        try await Task.sleep(for: .milliseconds(150))
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: main)
        try await Task.sleep(for: .milliseconds(250))
        #expect(panel.servedFocusForTests == served)
        #expect(!panel.isKeyWindow)

        let openHeight = panel.frame.height
        waly.collapse()
        try await Task.sleep(for: .milliseconds(80))
        #expect(panel.frame.height > idle.height - 1)
        #expect(panel.frame.height >= openHeight - 1)
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(50))
            if abs(panel.frame.height - idle.height) < 3 { break }
        }
        #expect(abs(panel.frame.height - idle.height) < 3)
        main.close()
    }
}
