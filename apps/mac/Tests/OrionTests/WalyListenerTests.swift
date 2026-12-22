import AVFAudio
import Foundation
import Speech
import Testing
@testable import Orion

@MainActor
struct WalyListenerTests {
    @Test func stoppingNeverWaitsForeverOnTheSpeechEngine() async {
        var gaveUp = false
        var resume: CheckedContinuation<Void, Never>?
        let started = ContinuousClock.now
        await WalyListener.finish(within: .milliseconds(200)) {
            // A finish that never returns by itself, like the engine with no sound.
            await withCheckedContinuation { resume = $0 }
        } giveUp: {
            gaveUp = true
            resume?.resume()
        }
        #expect(gaveUp)
        // Generous: the busy release build machine once took 2.07 s for a 0.2 s limit.
        #expect(ContinuousClock.now - started < .seconds(5))
    }

    @Test func aQuickFinishDoesNotGiveUp() async {
        var gaveUp = false
        await WalyListener.finish(within: .milliseconds(200)) {} giveUp: { gaveUp = true }
        try? await Task.sleep(for: .milliseconds(300))
        #expect(!gaveUp)
    }

    // MARK: Stopping the microphone (the 1.0.56 crash on the audio thread)

    @Test func theMicrophoneStopsTheEngineBeforeRemovingTheTap() throws {
        let (feed, _, _) = try Self.feed()
        let engine = FakeEngine(feed: feed)
        WalyMicrophone(engine: engine, feed: feed).shutDown()
        #expect(engine.calls == ["stop", "removeTap"])
    }

    @Test func buffersStopFlowingBeforeTheEngineStops() throws {
        let (feed, _, _) = try Self.feed()
        let engine = FakeEngine(feed: feed)
        WalyMicrophone(engine: engine, feed: feed).shutDown()
        // A tap callback still running while the engine stops must find the feed already closed.
        #expect(engine.feedClosedWhenStopped == true)
    }

    @Test func shuttingTheMicrophoneTwiceDoesNothingTheSecondTime() throws {
        let (feed, _, _) = try Self.feed()
        let engine = FakeEngine(feed: feed)
        let microphone = WalyMicrophone(engine: engine, feed: feed)
        microphone.shutDown()
        microphone.shutDown()
        #expect(engine.calls == ["stop", "removeTap"])
    }

    @Test func aClosedFeedDropsLateBuffers() async throws {
        let (feed, stream, done) = try Self.feed()
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: 256))
        buffer.frameLength = 256
        feed.push(buffer) // Before close: handed on.
        feed.close()
        feed.push(buffer) // A tap callback racing the stop: dropped.
        done()
        var count = 0
        for await _ in stream { count += 1 }
        #expect(count == 1)
    }

    @Test func aLateBufferFromAnotherThreadIsDropped() async throws {
        let (feed, stream, done) = try Self.feed()
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: 256))
        buffer.frameLength = 256
        feed.close()
        let pushed = UncheckedBuffer(buffer: buffer)
        await Task.detached { feed.push(pushed.buffer) }.value
        done()
        var count = 0
        for await _ in stream { count += 1 }
        #expect(count == 0)
    }

    // MARK: Stop and cancel with nothing open (no microphone needed)

    @Test func stopWithNothingOpenReturnsAtOnce() async {
        let listener = WalyListener()
        #expect(await listener.stop() == "")
    }

    @Test func doubleStopAndStopAfterCancelAreHarmless() async {
        let listener = WalyListener()
        listener.cancel()
        async let first = listener.stop()
        async let second = listener.stop()
        #expect(await first == "")
        #expect(await second == "")
        listener.cancel()
        #expect(await listener.stop() == "")
    }

    // MARK: Start, stop, cancel and a changing microphone, with fake system parts

    @Test func stopWithALiveSessionReturnsWhatWasHeard() async throws {
        let (listener, parts) = Self.listener()
        try await listener.start()
        parts.hear("make the hero ", final: true)
        parts.hear("bigger", final: false)
        await Self.wait { listener.transcript == "make the hero bigger" }
        #expect(await listener.stop() == "make the hero bigger")
        #expect(parts.finishes == 1)
        #expect(parts.opened.map(\.isOpen) == [false])
        #expect(parts.engines.first?.calls == ["stop", "removeTap"])
    }

    @Test func twoStopsOfALiveSessionFinishItOnce() async throws {
        let (listener, parts) = Self.listener()
        try await listener.start()
        parts.hear("hello", final: true)
        await Self.wait { listener.transcript == "hello" }
        async let first = listener.stop()
        async let second = listener.stop()
        #expect(await first == "hello")
        #expect(await second == "hello")
        #expect(parts.finishes == 1)
    }

    @Test func cancelDuringStopEndsTheStopAtOnce() async throws {
        let (listener, parts) = Self.listener()
        parts.finishHangs = true // Like the speech engine waiting for sound that never came.
        try await listener.start()
        parts.hear("hi", final: true)
        await Self.wait { listener.transcript == "hi" }
        let started = ContinuousClock.now
        let stopping = Task { await listener.stop() }
        await Self.wait { parts.finishes == 1 }
        listener.cancel()
        #expect(await stopping.value == "hi")
        #expect(parts.cancels >= 1)
        // Well under the 3 s the stop would otherwise wait before giving up.
        #expect(ContinuousClock.now - started < .seconds(2.5))
    }

    @Test func stopDuringStartKeepsTheMicrophoneClosed() async throws {
        let (listener, parts) = Self.listener()
        parts.holdAuthorize = true // The permission prompt is up.
        let starting = Task { try await listener.start() }
        await Self.wait { parts.isHoldingAuthorize }
        #expect(await listener.stop() == "")
        parts.releaseAuthorize()
        try await starting.value
        #expect(parts.speechStarts == 0)
        #expect(parts.opened.isEmpty)
    }

    @Test func aChangedInputReopensTheMicrophoneAndKeepsTheWords() async throws {
        let (listener, parts) = Self.listener()
        var lost = false
        listener.whenMicrophoneLost { lost = true }
        try await listener.start()
        parts.hear("make it ", final: true)
        await Self.wait { listener.transcript == "make it" || listener.transcript == "make it " }
        parts.changed?() // AirPods connected: AVAudioEngine stopped itself.
        #expect(parts.opened.map(\.isOpen) == [false, true])
        parts.hear("blue", final: true)
        await Self.wait { listener.transcript == "make it blue" }
        #expect(await listener.stop() == "make it blue")
        #expect(!lost)
        #expect(parts.opened.map(\.isOpen) == [false, false])
    }

    @Test func anInputThatCannotBeReopenedIsReportedAndTheWordsStay() async throws {
        let (listener, parts) = Self.listener()
        var lost = 0
        listener.whenMicrophoneLost { lost += 1 }
        try await listener.start()
        parts.hear("hello", final: true)
        await Self.wait { listener.transcript == "hello" }
        parts.micFailures = 1 // The microphone was unplugged and nothing replaced it.
        parts.changed?()
        #expect(lost == 1)
        #expect(parts.opened.map(\.isOpen) == [false])
        #expect(await listener.stop() == "hello")
    }

    @Test func endlessInputChangesStopAfterTheLimit() async throws {
        let (listener, parts) = Self.listener()
        var lost = 0
        listener.whenMicrophoneLost { lost += 1 }
        try await listener.start()
        for _ in 0..<WalyListener.reopenLimit { parts.changed?() }
        #expect(lost == 0)
        #expect(parts.opened.count == WalyListener.reopenLimit + 1)
        parts.changed?()
        #expect(lost == 1)
        #expect(parts.opened.allSatisfy { !$0.isOpen })
        _ = await listener.stop()
    }

    @Test func aChangeAfterStopOrCancelDoesNotReopen() async throws {
        let (listener, parts) = Self.listener()
        try await listener.start()
        let late = parts.changed
        _ = await listener.stop()
        late?()
        #expect(parts.opened.count == 1)
        try await listener.start()
        let late2 = parts.changed
        listener.cancel()
        late2?()
        #expect(parts.opened.count == 2)
        #expect(parts.opened.allSatisfy { !$0.isOpen })
    }

    @Test func aMicrophoneThatWillNotOpenFailsTheStartAndCancelsSpeech() async throws {
        let (listener, parts) = Self.listener()
        parts.micFailures = 1
        await #expect(throws: WalyListenerFailure.audio("No microphone")) { try await listener.start() }
        await Self.wait { parts.cancels == 1 }
        #expect(await listener.stop() == "")
    }

    private static func listener() -> (WalyListener, FakeParts) {
        let parts = FakeParts()
        return (WalyListener(parts: parts), parts)
    }

    /// Lets the listener's result reader catch up; gives up after a second.
    private static func wait(_ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(1)
        while !condition(), ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
    }

    static var testFormat: AVAudioFormat { format }

    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    /// A feed in the same format as the microphone (no converter). Calling `done` finishes the
    /// stream, so a test can count what came through.
    private static func feed() throws -> (WalyAudioFeed, AsyncStream<AnalyzerInput>, done: () -> Void) {
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let feed = try #require(WalyAudioFeed(from: format, to: format, continuation: continuation))
        return (feed, stream, { continuation.finish() })
    }
}

final class FakeEngine: WalyAudioEngine {
    let feed: WalyAudioFeed
    var calls: [String] = []
    var feedClosedWhenStopped: Bool?

    init(feed: WalyAudioFeed) { self.feed = feed }

    func stop() {
        feedClosedWhenStopped = feed.isClosed
        calls.append("stop")
    }

    func removeInputTap() { calls.append("removeTap") }
}

private struct UncheckedBuffer: @unchecked Sendable { let buffer: AVAudioPCMBuffer }

/// The system side of the listener, faked: permission, the speech engine and the microphone.
@MainActor
final class FakeParts: WalyListenerParts {
    var holdAuthorize = false
    var finishHangs = false
    var micFailures = 0
    private(set) var speechStarts = 0, finishes = 0, cancels = 0
    private(set) var opened: [WalyMicrophone] = []
    private(set) var engines: [FakeEngine] = []
    private(set) var changed: (@MainActor () -> Void)?
    private var authorizing: CheckedContinuation<Void, Never>?
    private var finishing: CheckedContinuation<Void, Never>?
    private var results: AsyncThrowingStream<WalyHeard, any Error>.Continuation?

    var isHoldingAuthorize: Bool { authorizing != nil }

    func authorize() async throws(WalyListenerFailure) {
        if holdAuthorize { await withCheckedContinuation { authorizing = $0 } }
    }

    func releaseAuthorize() {
        authorizing?.resume()
        authorizing = nil
    }

    func startSpeech(reading audio: AsyncStream<AnalyzerInput>,
                     preparing: @escaping @MainActor (Bool) -> Void) async throws(WalyListenerFailure) -> WalySpeechSession {
        speechStarts += 1
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: WalyHeard.self)
        results = continuation
        return WalySpeechSession(format: WalyListenerTests.testFormat, results: stream,
                                 finish: { [weak self] in await self?.finish() },
                                 cancel: { [weak self] in await self?.cancel() })
    }

    func openMicrophone(to format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation,
                        changed: @escaping @MainActor () -> Void) throws(WalyListenerFailure) -> WalyMicrophone {
        if micFailures > 0 {
            micFailures -= 1
            throw .audio("No microphone")
        }
        let feed = WalyAudioFeed(from: format, to: format, continuation: continuation)!
        let engine = FakeEngine(feed: feed)
        let microphone = WalyMicrophone(engine: engine, feed: feed)
        engines.append(engine)
        opened.append(microphone)
        self.changed = changed
        return microphone
    }

    func hear(_ text: String, final: Bool) {
        results?.yield(WalyHeard(text: text, isFinal: final))
    }

    private func finish() async {
        finishes += 1
        if finishHangs { await withCheckedContinuation { finishing = $0 } }
        results?.finish()
    }

    private func cancel() {
        cancels += 1
        finishing?.resume()
        finishing = nil
        results?.finish()
    }
}
