import AppKit
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

/// Review-only probes for PR 99. They print what happens; they are not part of the pull request.
@MainActor
@Suite(.serialized)
struct WalyReviewProbes {
    private func note(_ line: String) { print("PROBE \(line)") }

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

    private func layout(_ waly: WalyController) -> WalyCapsuleLayout {
        .init(state: waly.state, chat: waly.chatOpen, list: waly.listOpen, hasItems: !WalyWorkItem.items(waly.jobs).isEmpty)
    }

    /// Mirrors WalyCapsule.swift:44-45.
    private func showsReply(_ waly: WalyController) -> Bool {
        let mode = layout(waly)
        return WalyCapsuleLayout.showsReply(mode: mode, chatOpen: waly.chatOpen, hasReply: waly.reply != nil)
    }

    /// Follows sendToWaly: planning chip, "Working…", track, then Orion's answer.
    @Test func a_trackedRequestLeavesItsJob() async throws {
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.onSend = { [weak waly] _, _ in
            guard let waly else { return }
            let session = waly.session
            waly.noteJobProgress(session: session, "Working…", speak: false)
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
            note("tracked round \(round): state=\(waly.state) awaiting=\(waly.isAwaitingReply) items=\(WalyWorkItem.items(waly.jobs).map { "\($0.title)/\($0.status)" })")
        }
        try await Task.sleep(for: .seconds(2.6))
        note("tracked after 2.6 s: state=\(waly.state) layout=\(layout(waly)) items=\(WalyWorkItem.items(waly.jobs).count) canStartAnother=\(waly.beginJob(session: 99, title: "New", tool: "draw", targets: [], progress: ""))")
    }

    @Test func b_stopDiscardsTheTranscript() async {
        let listener = FakeListener()
        listener.heard = "Move the headline up and make it blue"
        let waly = WalyController(listener: listener, cursor: { _ in })
        var sent: [String] = []
        waly.onSend = { text, _ in sent.append(text) }
        waly.tap()
        await waly.settle()
        listener.transcript = "Move the headline up"
        await waly.keepListeningAsDraft() // The Stop button, WalyCapsule.swift:154
        await waly.expandChat()
        note("stop: sent=\(sent) draft=\"\(waly.draft)\" messages=\(waly.messages.count)")

        let other = WalyController(listener: listener, cursor: { _ in })
        other.tap()
        await other.settle()
        listener.transcript = "Move the headline up"
        await other.expandChat()
        note("expand: draft=\"\(other.draft)\" finalised would have been \"\(listener.heard)\" stopCalls=\(listener.stopped)")
    }

    @Test func c_repliesHiddenWhileAnotherJobRuns() async {
        let listener = FakeListener()
        listener.failure = .microphoneDenied
        let waly = WalyController(listener: listener, cursor: { _ in })
        waly.tap()
        await waly.settle()
        note("mic denied, nothing running: layout=\(layout(waly)) replyShown=\(showsReply(waly))")
        waly.cancel()
        waly.beginJob(session: 50, title: "Checkout", tool: "design_flow", targets: [], progress: "Screen 1")
        waly.tap()
        await waly.settle()
        note("mic denied, one job running: layout=\(layout(waly)) replyShown=\(showsReply(waly)) reply=\(waly.reply?.text ?? "nil")")
        waly.cancel()
        listener.failure = nil
        listener.heard = ""
        waly.tap(); await waly.settle(); waly.tap(); await waly.settle()
        note("nothing heard, one job running: state=\(waly.state) layout=\(layout(waly)) replyShown=\(showsReply(waly)) reply=\(waly.reply?.text ?? "nil")")
    }

    @Test func d_circlesOutliveTheDraft() async {
        let listener = FakeListener()
        let waly = WalyController(listener: listener, cursor: { _ in })
        var circles = 0
        waly.onSend = { _, strokes in circles = strokes.count }
        waly.tap(); await waly.settle()
        listener.transcript = "Move this"
        listener.heard = "Move this"
        waly.beginStroke(at: .zero); waly.extendStroke(to: CGPoint(x: 20, y: 20)); waly.endStroke()
        await waly.expandChat()
        waly.draft = "" // The user deletes the draft, closes the chat, and asks something else later.
        waly.collapse()
        await waly.expandChat()
        waly.draft = "What is on the pricing page?"
        waly.sendDraft(); await waly.settle()
        note("circles sent with an unrelated message: \(circles)")
    }

    @Test func f_idleCost() async throws {
        func cpu() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
        let before = cpu()
        try await Task.sleep(for: .seconds(5))
        let blank = cpu() - before
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 210, height: 58), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: WalyCapsule(controller: waly, available: 1200).fixedSize())
        window.orderFrontRegardless()
        try await Task.sleep(for: .seconds(1))
        let start = cpu()
        try await Task.sleep(for: .seconds(8))
        note(String(format: "idle capsule cpu=%.2f%% of a core, baseline=%.2f%%, occluded=%@", (cpu() - start) / 8 * 100, blank / 5 * 100,
                    window.occlusionState.contains(.visible) ? "no" : "yes"))
        window.close()
    }

    /// Stills of the states the pull request did not capture.
    @Test func g_stills() async throws {
        guard let root = ProcessInfo.processInfo.environment["WALY_CAPSULE_SNAPSHOTS"] else { return }
        let dir = URL(fileURLWithPath: root, isDirectory: true)
        let long = "I can't hear you yet. Turn on the microphone for Orion in System Settings → Privacy & Security → Microphone."
        let idle = WalyController(listener: FakeListener(), cursor: { _ in })
        idle.say(.init(text: long, style: .bubble)); idle.showFailure()
        try await still(idle, "reply-idle", dir)
        let busy = WalyController(listener: FakeListener(), cursor: { _ in })
        busy.beginJob(session: 50, title: "Checkout", tool: "design_flow", targets: [], progress: "Screen 1")
        busy.say(.init(text: long, style: .bubble)); busy.showFailure()
        try await still(busy, "reply-hidden-while-working", dir)
    }

    private func still(_ waly: WalyController, _ name: String, _ dir: URL) async throws {
        let host = NSHostingView(rootView: WalyCapsule(controller: waly, available: 1200).fixedSize())
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(for: .seconds(4))
        host.frame.size = host.fittingSize
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent("\(name).png"))
        window.close()
    }
}
