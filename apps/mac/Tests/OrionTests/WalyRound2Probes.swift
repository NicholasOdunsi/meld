import AppKit
import ObjectiveC
import Observation
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

/// Like the real recogniser: finishing takes a moment, and the transcript stays until the next start.
@MainActor @Observable
private final class SlowListener: WalyListening {
    var transcript = ""
    var isPreparing = false
    var heard = ""
    func start() async throws(WalyListenerFailure) { transcript = "" }
    func stop() async -> String { try? await Task.sleep(for: .milliseconds(250)); return heard }
    func cancel() {}
}

@MainActor private var keyRequests = 0

@MainActor
@Suite(.serialized)
struct WalyRound2Probes {
    private func note(_ line: String) { print("R2 \(line)") }

    private func listening(_ words: String) async -> (WalyController, SlowListener) {
        let listener = SlowListener()
        let waly = WalyController(listener: listener, cursor: { _ in })
        waly.tap(); await waly.settle()
        listener.transcript = words; listener.heard = words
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

    @Test func a_doubledSpeech() async throws {
        do {
            let (waly, _) = await listening("Move the headline up")
            let first = Task { await waly.keepListeningAsDraft() }
            try await Task.sleep(for: .milliseconds(80))
            note("while Stop finishes: state=\(waly.state)")
            let second = Task { await waly.keepListeningAsDraft() }
            await first.value; await second.value
            note("Stop, Stop: draft=\"\(waly.draft)\"")
        }
        do {
            let (waly, _) = await listening("Move the headline up")
            let first = Task { await waly.keepListeningAsDraft() }
            try await Task.sleep(for: .milliseconds(80))
            await waly.expandChat(); await first.value
            note("Stop, Expand: draft=\"\(waly.draft)\"")
        }
        do {
            let (waly, _) = await listening("Move the headline up")
            var sent: [String] = []
            waly.onSend = { text, _ in sent.append(text) }
            let first = Task { await waly.keepListeningAsDraft() }
            try await Task.sleep(for: .milliseconds(80))
            waly.tap() // Send button or ⌥
            await first.value; await waly.settle()
            note("Stop, Send: sent=\(sent) draft=\"\(waly.draft)\" state=\(waly.state)")
        }
        do {
            let (waly, _) = await listening("Move the headline up")
            waly.applicationResignedActive() // WorkspaceScreen hides the capsule and keeps the words
            try await Task.sleep(for: .milliseconds(400))
            note("switch app while listening: draft=\"\(waly.draft)\" state=\(waly.state)")
        }
    }

    @Test func b_jobs() async throws {
        let waly = WalyController(listener: SlowListener(), cursor: { _ in })
        waly.onSend = { [weak waly] text, _ in // planner failed, then sendToWaly
            guard let waly else { return }
            let session = waly.session
            waly.endJob(session: session)
            waly.showChatWork(session: session, request: text)
            waly.applyOwned(.working, session: session)
            waly.track(knownMessageIDs: Set(waly.session > 1 ? ["me1"] : []), session: session)
        }
        await waly.expandChat()
        waly.draft = "Rework the hero"; waly.sendDraft(); await waly.settle()
        waly.observe(stream([("me1", false, "hero")], busy: true))
        waly.draft = "Rework the footer"; waly.sendDraft(); await waly.settle()
        waly.observe(stream([("me1", false, "hero"), ("me2", false, "footer")], busy: true))
        waly.observe(stream([("me1", false, "hero"), ("a1", true, "Done with the hero."), ("me2", false, "footer"), ("a2", true, "Done with the footer.")]))
        waly.observe(stream([("me1", false, "hero"), ("a1", true, "Done with the hero."), ("me2", false, "footer"), ("a2", true, "Done with the footer.")]))
        try await Task.sleep(for: .seconds(2.3))
        note("two chat requests, both answered: state=\(waly.state) awaiting=\(waly.isAwaitingReply) items=\(WalyWorkItem.items(waly.jobs).map(\.title))")

        let ask = WalyController(listener: SlowListener(), cursor: { _ in })
        ask.apply(.tap); ask.apply(.tap)
        ask.showChatWork(session: ask.session, request: "Rework the hero")
        ask.track(knownMessageIDs: [], session: ask.session)
        ask.observe(stream([("me", false, "hero")], star: "working", source: "me"))
        ask.observe(stream([("me", false, "hero"), ("q", true, "Which colour?")], star: "needs_you", source: "me"))
        ask.observe(stream([("me", false, "hero"), ("q", true, "Which colour?"), ("me3", false, "blue")], star: "working", source: "me"))
        note("Orion asks, then resumes: state=\(ask.state) items=\(WalyWorkItem.items(ask.jobs).count)")
    }

    private func question(_ message: String) -> WorkspaceModel.WalyQuestion {
        .init(message: message, button: "Yes", accept: { _ in }, answer: { _ in })
    }

    @Test func c_questions() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WorkspaceModel(projectID: "p", docStore: WorkspaceDocStore(root: root))
        let waly = WalyController(listener: SlowListener(), cursor: { _ in })
        waly.apply(.tap); waly.apply(.tap)
        let asker = waly.session
        waly.tap(); await waly.settle() // the owner starts talking while the first request works
        WorkspaceScreen.offer(question("Open the live site?"), model: model, waly: waly, session: asker)
        await waly.keepListeningAsDraft()
        WorkspaceScreen.presentPendingQuestion(model: model, waly: waly, state: waly.state)
        try await Task.sleep(for: .milliseconds(50))
        let layer = WorkspaceScreen.showsActionLayer(stagedLink: model.stagedLink != nil, developmentSetup: model.developmentSetup != nil,
                                                     websiteBuild: model.websiteBuild != nil, docUndo: model.walyDocUndo != nil)
        note("question from a background job: model has it=\(model.walyQuestion != nil) capsule buttons=\(waly.prompt != nil) in chat=\(waly.messages.contains { $0.text.contains("live site") }) workspace bubble=\(layer)")

        let other = WalyController(listener: SlowListener(), cursor: { _ in })
        other.onSend = { _, _ in model.walyQuestion = nil } // WorkspaceScreen.swift:163
        other.apply(.tap); other.apply(.tap)
        model.walyQuestion = nil
        let before = other.focusRequest
        WorkspaceScreen.offer(question("Design a screen?"), model: model, waly: other, session: other.session)
        try await Task.sleep(for: .milliseconds(50))
        note("Waly asks by itself: chat opened=\(other.chatOpen) keyboard requests=\(other.focusRequest - before)")
        other.draft = "No, change the footer"; other.sendDraft(); await other.settle()
        note("after typing another request: model question=\(model.walyQuestion != nil) old buttons still in chat=\(other.prompt?.message ?? "none")")
        other.cancel()
        note("after Esc/cancel: old buttons still in chat=\(other.prompt?.message ?? "none")")
    }

    @Test func d_circles() async throws {
        func circle(_ name: String) -> WalyCapturedCircle {
            .init(circle: WalyCircle(tool: .canvas, detail: name, screenID: name, screenIDs: [name]), png: nil, things: [], taskID: nil, live: false, pageID: nil)
        }
        let waly = WalyController(listener: SlowListener(), cursor: { _ in })
        waly.resolveStroke = { stroke in
            let slow = stroke[0].x < 50
            try? await Task.sleep(for: .milliseconds(slow ? 300 : 50))
            return circle(slow ? "first" : "second")
        }
        func draw(_ x: CGFloat) { waly.beginStroke(at: CGPoint(x: x, y: 0)); waly.extendStroke(to: CGPoint(x: x + 20, y: 20)); waly.endStroke() }
        waly.tap(); await waly.settle(); draw(0); draw(100)
        await waly.waitForCircles()
        note("two circles, first resolves slower: order=\(waly.drawnCircles.map { $0.circle.detail ?? "" })")
        waly.cancel()
        waly.tap(); await waly.settle(); draw(0)
        waly.cancel()
        waly.tap(); await waly.settle()
        try await Task.sleep(for: .milliseconds(400))
        note("circle drawn, Esc, new request: circles on the new request=\(waly.drawnCircles.map { $0.circle.detail ?? "" })")
        waly.cancel()

        let silent = SlowListener()
        let quiet = WalyController(listener: silent, cursor: { _ in })
        quiet.resolveStroke = { _ in circle("headline") }
        quiet.tap(); await quiet.settle()
        quiet.beginStroke(at: .zero); quiet.extendStroke(to: CGPoint(x: 20, y: 20)); quiet.endStroke()
        await quiet.keepListeningAsDraft()
        await quiet.expandChat(); quiet.collapse(); await quiet.expandChat()
        quiet.draft = "What is on the pricing page?"
        note("circle with no words, then an unrelated typed message: circles attached=\(quiet.draftCircles.count)")
    }

    @Test func e_realPanel() async throws {
        let main = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 500, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let listener = SlowListener()
        let waly = WalyController(listener: listener, cursor: { _ in })
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(500))
        let panel = try #require(NSApplication.shared.windows.first { $0 is WalyPanelAnchor.Panel && $0.isVisible })
        note("another app in front: appActive=\(NSApp.isActive) capsule visible=\(panel.isVisible) hidesOnDeactivate=\(panel.hidesOnDeactivate) level=\(panel.level.rawValue) allSpaces=\(panel.collectionBehavior.contains(.canJoinAllSpaces))")
        note("capsule frame=\(panel.frame) Orion window frame=\(main.frame) inside=\(main.frame.contains(panel.frame))")
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        try await Task.sleep(for: .milliseconds(100))
        note("after didResignActive: capsule visible=\(panel.isVisible)")

        waly.tap(); await waly.settle()
        var widths: [Int] = []
        let words = "Include the latest feedback from design and highlight the three biggest changes".split(separator: " ")
        for step in 0..<56 {
            if step % 4 == 0, step / 4 < words.count { listener.transcript += (step == 0 ? "" : " ") + words[step / 4] }
            try await Task.sleep(for: .milliseconds(30))
            widths.append(Int(panel.frame.width))
        }
        let drops = zip(widths, widths.dropFirst()).filter { $0.1 < $0.0 }.count
        note("window width as words arrive (30 ms apart)=\(widths) shrank \(drops) times")
        listener.heard = listener.transcript
        await waly.keepListeningAsDraft()

        let block: @convention(block) (AnyObject) -> Void = { _ in MainActor.assumeIsolated { keyRequests += 1 } }
        class_replaceMethod(type(of: panel), #selector(NSWindow.makeKey), imp_implementationWithBlock(block), "v@:")
        await waly.expandChat()
        try await Task.sleep(for: .milliseconds(700))
        note("open chat: keyboard requests=\(keyRequests)")
        keyRequests = 0
        NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: main)
        try await Task.sleep(for: .milliseconds(100))
        note("return to the workspace window: keyboard requests=\(keyRequests)")
        // A dialog removes the anchor and puts it back (WorkspaceScreen.swift:90).
        main.contentView = NSView()
        try await Task.sleep(for: .milliseconds(100))
        let rebuilt = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        rebuilt.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        main.contentView?.addSubview(rebuilt)
        try await Task.sleep(for: .milliseconds(400))
        note("after a dialog closes with chat open: keyboard requests=\(keyRequests)")
        waly.collapse()
        main.contentView = NSView()
        main.close()
    }

    @Test func f_stills() async throws {
        guard let root = ProcessInfo.processInfo.environment["WALY_CAPSULE_SNAPSHOTS"] else { return }
        let dir = URL(fileURLWithPath: root, isDirectory: true)
        let busy = WalyController(listener: SlowListener(), cursor: { _ in })
        busy.beginJob(session: 50, title: "Checkout", tool: "design_flow", targets: [], progress: "Screen 1")
        busy.say(.init(text: "I can't hear you yet. Turn on the microphone for Orion in System Settings → Privacy & Security → Microphone.", style: .bubble))
        busy.showFailure()
        try await still(busy, "error-while-working", dir, wait: 3.4)
        let asked = WalyController(listener: SlowListener(), cursor: { _ in })
        asked.say(.init(text: "Would you like me to design a screen on Canvas?", style: .bubble))
        asked.prompt = .init(message: "", acceptTitle: "Design a screen", declineTitle: "Just answer", accept: {}, decline: {})
        await asked.expandChat()
        try await still(asked, "question-in-chat", dir, wait: 0.9)
        let long = WalyController(listener: SlowListener(), cursor: { _ in })
        long.say(.init(text: String(repeating: "I looked at the pricing page and there are several ways to do this. ", count: 14) + "Which one do you want?", style: .bubble))
        long.showFailure()
        try await still(long, "long-question", dir, wait: 1.2)
    }

    private func still(_ waly: WalyController, _ name: String, _ dir: URL, wait: Double) async throws {
        let main = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: WalyPanelAnchor(controller: waly, isActive: { true }).frame(width: 10, height: 10))
        host.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        if main.contentView == nil { main.contentView = NSView() }
        main.contentView?.addSubview(host)
        main.orderFrontRegardless()
        try await Task.sleep(for: .seconds(wait))
        let panel = try #require(NSApplication.shared.windows.last { $0 is WalyPanelAnchor.Panel && $0.isVisible })
        let view = try #require(panel.contentView)
        let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent("\(name).png"))
        note("still \(name): window=\(panel.frame.size)")
        waly.collapse(); main.contentView = NSView(); main.close()
    }
}
