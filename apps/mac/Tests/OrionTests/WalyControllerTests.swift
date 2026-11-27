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
    /// When true, each `start()` waits until `release()` lets it through (oldest first).
    var holdStart = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func start() async throws(WalyListenerFailure) {
        started += 1
        if holdStart { await withCheckedContinuation { held.append($0) } }
        if let failure { throw failure }
    }
    func release() { if !held.isEmpty { held.removeFirst().resume() } }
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

extension WalyControllerTests {
    /// Lets released listener tasks run to completion.
    private func drain() async { for _ in 0..<20 { await Task.yield() } }

    @Test func cancelThenSummonAgainListens() async {
        let (waly, listener, _) = make()
        waly.tap(); await waly.settle()
        waly.cancel()
        waly.tap(); await waly.settle()
        #expect(waly.state == .listening)
        #expect(listener.cancelled >= 1)
    }

    @Test func anOldStartCannotMakeANewSummonReady() async {
        let (waly, listener, _) = make()
        listener.holdStart = true
        waly.tap()
        await drain()
        waly.cancel()
        waly.tap()
        await drain()
        listener.release() // the first summon's start finishes late
        await drain()
        #expect(waly.state == .summoned)
        listener.release()
        await waly.settle()
        #expect(waly.state == .listening)
    }

    @Test func anOldStartFailureLeavesNoBubble() async {
        let (waly, listener, cursor) = make()
        listener.holdStart = true
        listener.failure = .microphoneDenied
        waly.tap()
        await drain()
        waly.cancel()
        listener.release()
        await drain()
        #expect(waly.state == .resting)
        #expect(waly.reply == nil)
        #expect(cursor.events == [true, false])
    }

    @Test func escInThinkingIgnoresTheLateTranscript() async {
        let (waly, listener, _) = make()
        var sent: [String] = []
        waly.onSend = { sent.append($0) }
        listener.holdStart = true
        listener.heard = "too late"
        waly.tap()
        await drain()
        waly.tap() // thinking, still waiting for start
        waly.cancel()
        listener.release()
        await drain()
        #expect(sent.isEmpty)
        #expect(waly.state == .resting)
        #expect(waly.reply == nil)
    }

    @Test func escClearsAFadingPill() {
        let (waly, _, _) = make()
        waly.say(.pill("Done"))
        waly.cancel()
        #expect(waly.reply == nil)
    }

    @Test func cancelTearsDownEvenWithNothingToCancel() async {
        let (waly, listener, cursor) = make()
        listener.holdStart = true
        waly.tap()
        await drain()
        waly.tap() // thinking: mic still opening
        waly.cancel()
        waly.cancel() // a second cancel (e.g. leaving the workspace) is harmless
        #expect(listener.cancelled == 1)
        #expect(cursor.events == [true, false])
        listener.release()
        await drain()
    }
}

@MainActor final class CursorLog { var events: [Bool] = [] }
