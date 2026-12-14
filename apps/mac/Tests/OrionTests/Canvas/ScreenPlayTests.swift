import CoreGraphics
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct ScreenPlayTests {
    private struct Fixture {
        let store: BoardStore
        let host: LiveScreenHost
        let engine: FakeLiveEngine
        let source: FakeBoardSource
        let frameID: String
        let otherID: String
    }

    private func fixture() async -> Fixture {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        let frame = BoardFactory.screenFrame(screenID: "ds-1", rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: store.ids)
        let other = BoardFactory.screenFrame(screenID: "ds-2", rect: CGRect(x: 500, y: 0, width: 390, height: 844), ids: store.ids)
        store.edit { $0.append(frame); $0.append(other) }
        let engine = FakeLiveEngine()
        return Fixture(store: store, host: LiveScreenHost(store: store, engine: engine), engine: engine, source: source,
                       frameID: frame.id, otherID: other.id)
    }

    private func awake(_ host: LiveScreenHost) async -> LiveScreenSession? {
        guard let session = host.session else { return nil }
        for _ in 0..<200 where session.state != .live { try? await Task.sleep(for: .milliseconds(10)) }
        return session
    }

    /// A hop stays on `previous` until the next page has painted. This paints it, then returns what's shown.
    private func completeHop(_ host: LiveScreenHost, replacing previous: LiveScreenSession) async throws -> LiveScreenSession {
        if host.session !== previous, host.incoming == nil {
            return try #require(await awake(host))
        }
        for _ in 0..<200 where host.incoming == nil && host.session === previous {
            try? await Task.sleep(for: .milliseconds(10))
        }
        if let incoming = host.incoming {
            for _ in 0..<200 where incoming.state == .opening { try? await Task.sleep(for: .milliseconds(10)) }
            if incoming.state == .live, !incoming.hasPainted { incoming.markPainted() }
            for _ in 0..<200 where host.session !== incoming { try? await Task.sleep(for: .milliseconds(10)) }
        }
        return try #require(await awake(host))
    }

    /// The owner couldn't see which screen was which: only the play button was drawn.
    @Test func aDesignScreenIsNamedFromTheProjectScreens() {
        let screens = [StreamScreen(id: "AB12", name: "Settings", state: .built, versionID: "v1",
                                    formFactor: "mobile", createdAt: .distantPast, updating: false)]
        #expect(ScreenPlayPlacement.designName(boardScreenID: "ds-ab12", screens: screens) == "Settings")
        #expect(ScreenPlayPlacement.designName(boardScreenID: "ds-zz99", screens: screens) == nil)
        #expect(ScreenPlayPlacement.designName(boardScreenID: "pasted-1", screens: screens) == nil)
    }

    @Test func theNameSitsLeftOfThePlayButtonOnTheSameRow() throws {
        let box = CGRect(x: 100, y: 200, width: 390, height: 844)
        let name = try #require(ScreenPlayPlacement.nameFrame(forScreen: box))
        let play = try #require(ScreenPlayPlacement.frame(forScreen: box, in: CGSize(width: 2000, height: 2000)))
        #expect(name.minX == box.minX)
        #expect(name.maxX < play.minX)
        #expect(name.midY == play.midY)
        #expect(ScreenPlayPlacement.nameFrame(forScreen: CGRect(x: 0, y: 0, width: 40, height: 80)) == nil)
    }

    @Test func aSleepingScreenShowsPlay() async {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        #expect(f.host.playState(of: f.frameID) == .play)
    }

    @Test func playOnASleepingScreenWakesItStraightIntoUseItMode() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        f.host.togglePlay(f.frameID)
        let session = try #require(await awake(f.host))
        #expect(session.elementID == f.frameID)
        #expect(session.usingIt)
        #expect(f.host.playState(of: f.frameID) == .stop)
        // The tweak panel follows the screen.
        #expect(f.store.selection == [f.frameID])
    }

    @Test func playWakesEvenWhenAnotherToolIsActive() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        f.store.tool = .rectangle
        f.host.togglePlay(f.frameID)
        _ = try #require(await awake(f.host))
        #expect(f.store.tool == .select)
    }

    @Test func pressingAgainReturnsToTweakModeAndAgainToUseIt() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        f.host.togglePlay(f.frameID)
        let session = try #require(await awake(f.host))
        f.host.togglePlay(f.frameID)
        #expect(f.host.session === session, "the same awake screen, not a new one")
        #expect(session.usingIt == false)
        #expect(f.host.playState(of: f.frameID) == .play)
        f.host.togglePlay(f.frameID)
        #expect(session.usingIt)
        #expect(f.host.playState(of: f.frameID) == .stop)
    }

    @Test func doubleClickWakesStraightIntoUseItMode() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        f.host.use(f.frameID)
        let session = try #require(await awake(f.host))
        #expect(session.usingIt)
        #expect(f.host.playState(of: f.frameID) == .stop)
        // A second double-click leaves it in use. Edit is what opens tweak mode.
        f.host.use(f.frameID)
        #expect(session.usingIt)
        f.host.edit(f.frameID)
        #expect(f.host.session === session)
        #expect(session.usingIt == false)
        #expect(f.host.playState(of: f.frameID) == .play)
    }

    @Test func escapePutsTheScreenToSleepAndOpeningAgainPlays() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        f.host.togglePlay(f.frameID)
        let session = try #require(await awake(f.host))
        session.receive(.escape)
        for _ in 0..<200 where f.host.session != nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.host.session == nil)
        #expect(f.host.playState(of: f.frameID) == .play)
        // open() is the old double-click path. It plays; Edit is what opens tweak mode.
        f.host.open(f.frameID)
        let again = try #require(await awake(f.host))
        #expect(again !== session)
        #expect(again.usingIt)
        #expect(f.host.playState(of: f.frameID) == .stop)
    }

    @Test func theButtonOnlyShowsStopOnItsOwnScreen() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        f.host.togglePlay(f.frameID)
        _ = try #require(await awake(f.host))
        #expect(f.host.playState(of: f.otherID) == .play)
        // Play on the other screen wakes it into use-it mode and the first one goes to sleep.
        f.host.togglePlay(f.otherID)
        let second = try #require(await awake(f.host))
        #expect(second.elementID == f.otherID)
        #expect(second.usingIt)
        #expect(f.host.playState(of: f.frameID) == .play)
        #expect(f.host.playState(of: f.otherID) == .stop)
    }

    @Test func aFailedScreenWakesAgainOnPlay() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        f.engine.opened = .error("boom")
        f.host.togglePlay(f.frameID)
        let failed = try #require(f.host.session)
        for _ in 0..<200 where !failed.isFailed { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.host.playState(of: f.frameID) == .play)
        f.engine.opened = .ok(session: "abc", document: "<html>Hi</html>", kind: "react", files: [:], entry: "App.tsx", editable: true)
        f.host.togglePlay(f.frameID)
        let retry = try #require(await awake(f.host))
        #expect(retry !== failed)
        #expect(retry.usingIt)
    }

    // MARK: Following buttons

    private let flowScreens = [
        StreamScreen(id: "1", name: "Welcome", state: .built, versionID: "v1", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "welcome"),
        StreamScreen(id: "2", name: "Sign up", state: .built, versionID: "v2", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "signup"),
        StreamScreen(id: "3", name: "Dashboard", state: .built, versionID: "v3", formFactor: "desktop",
                     createdAt: .distantPast, updating: false, screenKey: "dashboard"),
    ]

    private func playing(_ f: Fixture) async throws -> LiveScreenSession {
        let screens = flowScreens
        f.host.screens = { screens }
        f.host.togglePlay(f.frameID)
        return try #require(await awake(f.host))
    }

    @Test func aButtonOpensItsScreenInTheSameFrame() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        let second = try await completeHop(f.host, replacing: first)
        #expect(second !== first)
        #expect(second.elementID == f.frameID)
        #expect(second.boardScreenID == "ds-2")
        #expect(second.usingIt)
        #expect(f.engine.openedScreens == ["ds-1", "ds-2"])
        #expect(f.host.canGoBack(f.frameID))
        #expect(f.host.canGoBack(f.otherID) == false)
        #expect(f.host.playState(of: f.frameID) == .stop)
        #expect(f.store.selection == [f.frameID])
    }

    @Test func backReturnsToTheScreenBefore() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        let second = try await completeHop(f.host, replacing: first)
        f.host.back(f.frameID)
        let third = try await completeHop(f.host, replacing: second)
        #expect(third.boardScreenID == "ds-1")
        #expect(third.usingIt)
        #expect(f.host.canGoBack(f.frameID) == false)
    }

    @Test func aButtonWithNoScreenSaysSo() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("pricing"))
        #expect(f.host.session === first)
        #expect(f.store.notice == "That button doesn't lead anywhere yet")
        #expect(f.host.canGoBack(f.frameID) == false)
    }

    @Test func gotoIsIgnoredWhileTweaking() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let screens = flowScreens
        f.host.screens = { screens }
        f.host.edit(f.frameID)
        let session = try #require(await awake(f.host))
        #expect(session.usingIt == false)
        session.receive(.goto("signup"))
        #expect(f.host.session === session)
        #expect(f.engine.openedScreens == ["ds-1"])
    }

    @Test func stopReturnsToTheFramesOwnScreenInTweakMode() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        let second = try await completeHop(f.host, replacing: first)
        f.host.togglePlay(f.frameID)
        let home = try await completeHop(f.host, replacing: second)
        #expect(home.boardScreenID == "ds-1")
        #expect(home.usingIt == false)
        #expect(f.host.route == nil)
        #expect(f.host.playState(of: f.frameID) == .play)
    }

    @Test func aScreenOfAnotherShapeLetterboxes() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        #expect(f.host.pageSize == nil)
        first.receive(.goto("dashboard"))
        let dash = try await completeHop(f.host, replacing: first)
        #expect(f.host.pageSize == BoardScreenFrames.size(for: "desktop"))
        f.host.back(f.frameID)
        _ = try await completeHop(f.host, replacing: dash)
        #expect(f.host.pageSize == nil)
    }

    @Test func playFromStartReopensTheOwnScreenInUseItMode() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        let second = try await completeHop(f.host, replacing: first)
        f.host.playFromStart(f.frameID)
        let again = try await completeHop(f.host, replacing: second)
        #expect(again.boardScreenID == "ds-1")
        #expect(again.usingIt)
        #expect(f.host.route == nil)
    }

    @Test func aFollowKeepsTheCurrentPageUntilTheNextOnePaints() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.markPainted()
        first.receive(.goto("signup"))
        let incoming = try #require(f.host.incoming)
        #expect(f.host.session === first)
        #expect(incoming.boardScreenID == "ds-2")
        #expect(f.host.playState(of: f.frameID) == .stop)
        #expect(f.host.canGoBack(f.frameID) == false)
        #expect(f.host.pageSize == nil)
        for _ in 0..<200 where incoming.state == .opening { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.host.session === first, "still the page that was up, until the next one paints")
        #expect(f.host.playState(of: f.frameID) == .stop)
        incoming.markPainted()
        #expect(f.host.session === incoming)
        #expect(f.host.playState(of: f.frameID) == .stop)
        #expect(f.host.canGoBack(f.frameID))
    }

    @Test func backKeepsTheCurrentPageUntilThePreviousOnePaints() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("signup"))
        let second = try await completeHop(f.host, replacing: first)
        f.host.back(f.frameID)
        #expect(f.host.session === second)
        #expect(f.host.playState(of: f.frameID) == .stop)
        let incoming = try #require(f.host.incoming)
        #expect(incoming.boardScreenID == "ds-1")
        for _ in 0..<200 where incoming.state == .opening { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.host.session === second)
        incoming.markPainted()
        #expect(f.host.session === incoming)
        #expect(f.host.canGoBack(f.frameID) == false)
        #expect(incoming.usingIt)
    }

    @Test func aFailedHopStaysOnTheCurrentPage() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        f.engine.openErrors["ds-2"] = "nope"
        first.receive(.goto("signup"))
        for _ in 0..<200 where f.host.navigationError == nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.host.session === first)
        #expect(f.host.incoming == nil)
        #expect(f.host.navigationError == "nope")
        #expect(f.host.playState(of: f.frameID) == .stop)
        #expect(f.host.canGoBack(f.frameID) == false)
        #expect(f.engine.closes.isEmpty)
    }

    @Test func aPageErrorOnTheWayStaysOnTheCurrentPage() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let first = try await playing(f)
        first.receive(.goto("dashboard"))
        let incoming = try #require(f.host.incoming)
        for _ in 0..<200 where incoming.state == .opening { try? await Task.sleep(for: .milliseconds(10)) }
        incoming.receive(.error("broke"))
        #expect(f.host.session === first)
        #expect(f.host.incoming == nil)
        #expect(f.host.navigationError == "broke")
        #expect(f.host.playState(of: f.frameID) == .stop)
        #expect(f.host.pageSize == nil)
    }

    @Test func playingWarmsAtMostTwoLinkedScreensAndDropsTheRest() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let screens = linkedScreens
        f.host.screens = { screens }
        f.host.togglePlay(f.frameID)
        _ = try #require(await awake(f.host))
        for _ in 0..<200 where f.host.prepared.count < LiveScreenHost.preparedLimit {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(f.host.prepared.map(\.boardScreenID) == ["ds-2", "ds-3"])
        #expect(f.host.prepared.count == LiveScreenHost.preparedLimit)
        for _ in 0..<200 where !f.engine.openedScreens.contains("ds-2") || !f.engine.openedScreens.contains("ds-3") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(f.engine.openedScreens.contains("ds-4") == false)

        let first = try #require(f.host.session)
        let opened = f.engine.openedScreens.filter { $0 == "ds-2" }.count
        first.receive(.goto("signup"))
        let incoming = try #require(f.host.incoming)
        #expect(incoming.boardScreenID == "ds-2")
        #expect(f.engine.openedScreens.filter { $0 == "ds-2" }.count == opened, "the warmed page is reused")
        let second = try await completeHop(f.host, replacing: first)
        #expect(second.boardScreenID == "ds-2")
        for _ in 0..<200 where f.host.prepared.map(\.boardScreenID) != ["ds-5"] {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(f.host.prepared.map(\.boardScreenID) == ["ds-5"], "only the screen signup links to stays warm")
    }

    @Test func meldActionsWarmTheScreensTheyName() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        f.engine.opened = .ok(
            session: "abc",
            document: "<button data-meld-action=\"signup\">Go</button><a data-meld-action='dashboard'>Dash</a>",
            kind: "react", files: ["App.tsx": "Hi"], entry: "App.tsx", editable: true)
        let screens = [
            StreamScreen(id: "1", name: "Welcome", state: .built, versionID: "v1", formFactor: "mobile",
                         createdAt: .distantPast, updating: false, screenKey: "welcome"),
            StreamScreen(id: "2", name: "Sign up", state: .built, versionID: "v2", formFactor: "mobile",
                         createdAt: .distantPast, updating: false, screenKey: "signup"),
            StreamScreen(id: "3", name: "Dashboard", state: .built, versionID: "v3", formFactor: "desktop",
                         createdAt: .distantPast, updating: false, screenKey: "dashboard"),
        ]
        f.host.screens = { screens }
        f.host.togglePlay(f.frameID)
        _ = try #require(await awake(f.host))
        for _ in 0..<200 where f.host.prepared.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.host.prepared.map(\.boardScreenID) == ["ds-2", "ds-3"])
    }

    @Test func stoppingAndDeselectingCloseWarmedScreens() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let screens = linkedScreens
        f.host.screens = { screens }
        f.host.togglePlay(f.frameID)
        _ = try #require(await awake(f.host))
        for _ in 0..<200 where f.host.prepared.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.host.prepared.count == 2)
        f.host.togglePlay(f.frameID)
        #expect(f.host.prepared.isEmpty)
        #expect(f.host.playState(of: f.frameID) == .play)
        for _ in 0..<200 where f.engine.closes.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.engine.closes.count >= 2)

        f.host.togglePlay(f.frameID)
        _ = try #require(await awake(f.host))
        for _ in 0..<200 where f.host.prepared.count < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        let warmed = f.host.prepared.count
        #expect(warmed == 2)
        f.host.closeIfDeselected([])
        for _ in 0..<200 where f.host.session != nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(f.host.session == nil)
        #expect(f.host.prepared.isEmpty)
        #expect(f.host.incoming == nil)
    }

    @Test func aTapShowsProgressImmediatelyAndDoesNotWaitOnOtherWarms() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let screens = linkedScreens
        f.host.screens = { screens }
        f.engine.held = ["ds-2", "ds-3"]
        f.host.togglePlay(f.frameID)
        let first = try #require(await awake(f.host))
        for _ in 0..<200 where !f.engine.openedScreens.contains("ds-2") || !f.engine.openedScreens.contains("ds-3") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        first.receive(.goto("extra"))
        #expect(f.host.navigating)
        let next = try await completeHop(f.host, replacing: first)
        #expect(next.boardScreenID == "ds-4")
        #expect(f.host.navigating == false)
        #expect(f.engine.held.contains("ds-2"))
        #expect(f.engine.held.contains("ds-3"))
        f.engine.release("ds-2")
        f.engine.release("ds-3")
    }

    @Test func aTapOnAPageThatIsStillOpeningJumpsAheadAndClearsTheBarIfItFails() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let screens = linkedScreens
        f.host.screens = { screens }
        f.engine.held = ["ds-2"]
        f.host.togglePlay(f.frameID)
        let first = try #require(await awake(f.host))
        for _ in 0..<200 where !f.engine.openedScreens.contains("ds-2") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        first.receive(.goto("signup"))
        #expect(f.host.navigating)
        for _ in 0..<200 where !f.engine.boosted.contains("ds-2") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(f.engine.boosted.contains("ds-2"))
        f.engine.openErrors["ds-2"] = "nope"
        f.engine.release("ds-2")
        for _ in 0..<200 where f.host.navigationError == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(f.host.navigating == false)
        #expect(f.host.navigationError == "nope")
        #expect(f.host.session === first)
    }

    @Test func missingFlowHandlerWarmsEveryScreenAndKeepsTwoPages() async throws {
        let f = await fixture()
        defer { withExtendedLifetime(f.source) {} }
        let screens = linkedScreens
        let flow = StreamFlow(
            id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", name: "Welcome", kind: .design, status: .ready, starID: nil,
            plan: FlowPlan(screens: [
                FlowPlan.Screen(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil),
                FlowPlan.Screen(key: "signup", name: "Sign up", role: .main, from: nil, purpose: nil, samplePath: nil),
                FlowPlan.Screen(key: "dashboard", name: "Dashboard", role: .main, from: nil, purpose: nil, samplePath: nil),
                FlowPlan.Screen(key: "extra", name: "Extra", role: .main, from: nil, purpose: nil, samplePath: nil),
            ], links: []))
        f.host.screens = { screens }
        f.host.flows = { [flow] }
        f.host.togglePlay(f.frameID)
        _ = try #require(await awake(f.host))
        for _ in 0..<200 where f.engine.warmed.isEmpty {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(f.engine.flowRequests.first?.map(\.boardScreenID) == ["ds-1", "ds-2", "ds-3", "ds-4"])
        #expect(f.engine.warmed.first == ["ds-2", "ds-3", "ds-4"])
        for _ in 0..<200 where f.host.prepared.count < LiveScreenHost.preparedLimit {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(f.host.prepared.count == LiveScreenHost.preparedLimit)
        #expect(f.engine.openedScreens.contains("ds-4") == false)
    }

    private var linkedScreens: [StreamScreen] {
        [
            StreamScreen(id: "1", name: "Welcome", state: .built, versionID: "v1", formFactor: "mobile",
                         createdAt: .distantPast, updating: false, screenKey: "welcome", links: [
                            StreamScreenLink(label: "Sign up", targetKey: "signup"),
                            StreamScreenLink(label: "Dashboard", targetKey: "dashboard"),
                            StreamScreenLink(label: "Extra", targetKey: "extra"),
                         ]),
            StreamScreen(id: "2", name: "Sign up", state: .built, versionID: "v2", formFactor: "mobile",
                         createdAt: .distantPast, updating: false, screenKey: "signup",
                         links: [StreamScreenLink(label: "Done", targetKey: "done")]),
            StreamScreen(id: "3", name: "Dashboard", state: .built, versionID: "v3", formFactor: "desktop",
                         createdAt: .distantPast, updating: false, screenKey: "dashboard"),
            StreamScreen(id: "4", name: "Extra", state: .built, versionID: "v4", formFactor: "mobile",
                         createdAt: .distantPast, updating: false, screenKey: "extra"),
            StreamScreen(id: "5", name: "Done", state: .built, versionID: "v5", formFactor: "mobile",
                         createdAt: .distantPast, updating: false, screenKey: "done"),
        ]
    }

    @Test func theBackButtonSitsLeftOfPlayAndTheNameMakesRoom() throws {
        let box = CGRect(x: 100, y: 200, width: 390, height: 844)
        let play = try #require(ScreenPlayPlacement.frame(forScreen: box, in: CGSize(width: 2000, height: 2000)))
        let back = ScreenPlayPlacement.backFrame(besidePlay: play)
        #expect(back.maxX < play.minX)
        #expect(back.midY == play.midY)
        #expect(back.size == play.size)
        let name = try #require(ScreenPlayPlacement.nameFrame(forScreen: box, buttons: 2))
        #expect(name.maxX < back.minX)
        #expect(ScreenPlayPlacement.nameFrame(forScreen: box) == ScreenPlayPlacement.nameFrame(forScreen: box, buttons: 1))
    }

    // MARK: Placement

    private let view = CGSize(width: 1000, height: 700)

    @Test func theButtonSitsAboveTheTopRightCorner() throws {
        let box = CGRect(x: 100, y: 200, width: 300, height: 400)
        let button = try #require(ScreenPlayPlacement.frame(forScreen: box, in: view))
        #expect(button.maxX == box.maxX)
        #expect(button.maxY < box.minY)
        #expect(button.width == ScreenPlayPlacement.side)
        #expect(button.height == ScreenPlayPlacement.side)
    }

    @Test func theButtonKeepsItsSizeAtEveryZoom() throws {
        for scale in [0.2, 0.5, 1, 2, 4] {
            let box = CGRect(x: 100, y: 200, width: 390 * scale, height: 844 * scale)
            guard let button = ScreenPlayPlacement.frame(forScreen: box, in: view) else { continue }
            #expect(button.size == CGSize(width: ScreenPlayPlacement.side, height: ScreenPlayPlacement.side), "scale \(scale)")
        }
    }

    @Test func aFrameTooSmallOnScreenHidesTheButton() {
        #expect(ScreenPlayPlacement.frame(forScreen: CGRect(x: 100, y: 200, width: 30, height: 60), in: view) == nil)
        #expect(ScreenPlayPlacement.frame(forScreen: CGRect(x: 100, y: 200, width: 400, height: 10), in: view) == nil)
        #expect(ScreenPlayPlacement.frame(forScreen: CGRect(x: 100, y: 200, width: 60, height: 60), in: view) == nil)
        #expect(ScreenPlayPlacement.frame(forScreen: CGRect(x: 100, y: 200, width: 80, height: 60), in: view) != nil)
        // A selected card keeps its name when the frame is smaller than the bar would be.
        #expect(ScreenPlayPlacement.bar(forScreen: CGRect(x: 100, y: 200, width: 40, height: 80), in: view, selected: true) != nil)
        #expect(ScreenPlayPlacement.bar(forScreen: CGRect(x: 100, y: 200, width: 40, height: 80), in: view) == nil)
    }

    @Test func aFrameOutOfViewHidesTheButton() {
        #expect(ScreenPlayPlacement.frame(forScreen: CGRect(x: 2000, y: 200, width: 300, height: 400), in: view) == nil)
        #expect(ScreenPlayPlacement.frame(forScreen: CGRect(x: -900, y: 200, width: 300, height: 400), in: view) == nil)
    }

    @Test func doubleClickOnAScreenPlaysAndDoesNotEdit() async throws {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        let frame = BoardFactory.screenFrame(screenID: "ds-1", rect: CGRect(x: 40, y: 80, width: 390, height: 844), ids: store.ids)
        store.edit { $0.append(frame) }
        store.viewSize = CGSize(width: 1200, height: 900)
        let interaction = BoardInteraction(store: store)
        var played: [String] = []
        var edited: [String] = []
        interaction.onOpenScreen = { played.append($0) }
        interaction.onEditScreen = { edited.append($0) }
        interaction.mouseDown(at: CGPoint(x: 80, y: 120), modifiers: [], clickCount: 2)
        #expect(played == [frame.id])
        #expect(edited.isEmpty)
        interaction.noteHover(at: CGPoint(x: 80, y: 120))
        #expect(store.hoveredElementID == frame.id)
        // The header sits just above the card. Hovering it still counts as the card.
        interaction.noteHover(at: CGPoint(x: 80, y: 60))
        #expect(store.hoveredElementID == frame.id)
        interaction.noteHover(at: CGPoint(x: 80, y: 20))
        #expect(store.hoveredElementID == nil)
        withExtendedLifetime(source) {}
    }

    @Test func theTooltipAndLabelNameTheNextAction() {
        #expect(ScreenPlayPlacement.label(for: .play) == "Use it")
        #expect(ScreenPlayPlacement.label(for: .stop) == "Stop using it")
    }
}
