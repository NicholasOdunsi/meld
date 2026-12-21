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

    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!

    /// A feed in the same format as the microphone (no converter). Calling `done` finishes the
    /// stream, so a test can count what came through.
    private static func feed() throws -> (WalyAudioFeed, AsyncStream<AnalyzerInput>, done: () -> Void) {
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let feed = try #require(WalyAudioFeed(from: format, to: format, continuation: continuation))
        return (feed, stream, { continuation.finish() })
    }
}

private final class FakeEngine: WalyAudioEngine {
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
