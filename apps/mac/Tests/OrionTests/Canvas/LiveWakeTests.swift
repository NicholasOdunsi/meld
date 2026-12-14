import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct LiveWakeTests {
    private func session(_ engine: FakeLiveEngine) -> LiveScreenSession {
        LiveScreenSession(elementID: "frame-1", roomID: "room", boardScreenID: "ds-1", boardHTML: nil, engine: engine)
    }

    @Test func thePageCountsAsPaintedOnlyWhenTheViewSaysSo() async {
        let session = session(FakeLiveEngine())
        await session.open()
        #expect(session.state == .live)
        #expect(session.hasPainted == false)
        session.markPainted()
        #expect(session.hasPainted)
    }

    @Test func aClosedScreenIgnoresALatePaint() async {
        let session = session(FakeLiveEngine())
        await session.open()
        await session.close()
        session.markPainted()
        #expect(session.hasPainted == false)
    }

    @Test func reloadingCoversThePageAgain() async {
        let session = session(FakeLiveEngine())
        await session.open()
        session.markPainted()
        await session.reload()
        #expect(session.hasPainted == false)
    }

    @Test func theStillIsTakenOnlyOncePaintedAndLive() async {
        let session = session(FakeLiveEngine())
        var received: [String] = []
        session.stillProvider = { "<p>page</p>" }
        session.onStill = { received.append($0) }
        await session.open()
        await session.captureStill()
        #expect(received.isEmpty, "not painted yet")
        session.markPainted()
        await session.captureStill()
        #expect(received == ["<p>page</p>"])
    }

    @Test func anEmptyOrMissingCopyIsNotKept() async {
        let session = session(FakeLiveEngine())
        var received: [String] = []
        session.onStill = { received.append($0) }
        await session.open()
        session.markPainted()
        session.stillProvider = { "" }
        await session.captureStill()
        session.stillProvider = { nil }
        await session.captureStill()
        #expect(received.isEmpty)
    }

    @Test func aPageThatNeverAnswersDoesNotHoldUpSleeping() async {
        let session = session(FakeLiveEngine())
        session.stillProvider = {
            try? await Task.sleep(for: .seconds(30))
            return "<p>late</p>"
        }
        var received: [String] = []
        session.onStill = { received.append($0) }
        await session.open()
        session.markPainted()
        let clock = ContinuousClock()
        let took = await clock.measure { await session.captureStill() }
        #expect(took < .seconds(3))
        #expect(received.isEmpty)
    }

    @Test func aPaintSchedulesACopyOfThePageByItself() async {
        let session = session(FakeLiveEngine())
        var received: [String] = []
        session.stillProvider = { "<p>settled</p>" }
        session.onStill = { received.append($0) }
        await session.open()
        session.markPainted()
        for _ in 0..<200 where received.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(received == ["<p>settled</p>"])
    }

    @Test func goingToSleepTakesTheCopyBeforeLettingTheScreenGo() async throws {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        let frame = BoardFactory.screenFrame(screenID: "ds-1", rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: store.ids)
        store.edit { $0.append(frame) }
        let engine = FakeLiveEngine()
        let host = LiveScreenHost(store: store, engine: engine)
        var stills: [(String, String)] = []
        host.onStill = { id, html, _ in stills.append((id, html)) }

        host.open(frame.id)
        let session = try #require(host.session)
        for _ in 0..<200 where session.state != .live { try? await Task.sleep(for: .milliseconds(10)) }
        session.stillProvider = { "<p>as left</p>" }
        session.markPainted()
        host.sleep()
        for _ in 0..<200 where host.session != nil { try? await Task.sleep(for: .milliseconds(10)) }

        #expect(host.session == nil)
        #expect(stills.count == 1)
        #expect(stills.first?.0 == "ds-1")
        #expect(stills.first?.1 == "<p>as left</p>")
        withExtendedLifetime(source) {}
    }
}
