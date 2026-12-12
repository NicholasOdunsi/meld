import Foundation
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
}
