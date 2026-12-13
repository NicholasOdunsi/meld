import CoreGraphics
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct FlowCardLayerTests {
    private let flowID = "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"

    private var flow: StreamFlow {
        StreamFlow(id: flowID, name: "Onboarding", kind: .design, status: .ready, starID: nil, plan: FlowPlan(
            screens: [
                .init(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "signup", name: "Sign up", role: .main, from: nil, purpose: nil, samplePath: nil),
            ],
            links: [.init(from: "welcome", to: "signup", label: "Get started")]))
    }

    private let screens = [
        StreamScreen(id: "AAAA1", name: "Welcome", state: .built, versionID: "v1", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "welcome",
                     links: [.init(label: "Get started", targetKey: "signup")]),
        StreamScreen(id: "BBBB2", name: "Sign up", state: .built, versionID: "v2", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: "signup"),
    ]

    private func card(ids: BoardIDs) -> BoardElement {
        BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
    }

    @Test func aFoldedCardShowsItsStartOrItsShownScreen() throws {
        let ids = BoardIDs.counting(now: 1)
        var element = card(ids: ids)
        #expect(FlowCards.shownBoardScreenID(of: element, flows: [flow], screens: screens) == "ds-aaaa1")
        var state = try #require(FlowCardState(element: element))
        state.shown = "signup"
        state.write(to: &element)
        #expect(FlowCards.shownBoardScreenID(of: element, flows: [flow], screens: screens) == "ds-bbbb2")
        state.expanded = true
        state.write(to: &element)
        #expect(FlowCards.shownBoardScreenID(of: element, flows: [flow], screens: screens) == nil)
        #expect(FlowCards.shownBoardScreenID(of: card(ids: ids), flows: [], screens: screens) == nil)
    }

    @Test func theHeaderSitsAboveTheCard() throws {
        let box = CGRect(x: 100, y: 200, width: 390, height: 844)
        let header = try #require(FlowCardPlacement.header(forCard: box, in: CGSize(width: 2000, height: 2000)))
        #expect(header.minX == box.minX)
        #expect(header.width == box.width)
        #expect(header.maxY < box.minY)
        #expect(FlowCardPlacement.header(forCard: CGRect(x: 0, y: 100, width: 40, height: 120), in: CGSize(width: 2000, height: 2000)) == nil)
        #expect(FlowCardPlacement.header(forCard: CGRect(x: 3000, y: 100, width: 390, height: 844), in: CGSize(width: 2000, height: 2000)) == nil)
        #expect(FlowCardPlacement.countLabel(1) == "1 screen")
    }

    @Test func aPhoneCardKeepsItsHeaderAtAQuarterZoom() throws {
        // 390 points wide at 25%: a single screen shows its ▶ here, so the flow card does too.
        let box = CGRect(x: 100, y: 200, width: 97.5, height: 211)
        #expect(FlowCardPlacement.header(forCard: box, in: CGSize(width: 2000, height: 2000)) != nil)
    }

    @Test func anOpenMapsHeaderStaysOnScreenAboveTheNames() throws {
        let view = CGSize(width: 1200, height: 800)
        let map = CGRect(x: 300, y: 200, width: 3000, height: 500)
        let header = try #require(FlowCardPlacement.header(forCard: map, in: view, expanded: true))
        #expect(header.minX == 300 && header.maxX == 1200 - FlowCardPlacement.edgeInset)
        let folded = try #require(FlowCardPlacement.header(forCard: map, in: view))
        #expect(header.minY == folded.minY - FlowCardPlacement.mapNameRow)
        let leftOff = try #require(FlowCardPlacement.header(forCard: CGRect(x: -500, y: 200, width: 900, height: 500), in: view))
        #expect(leftOff.minX == FlowCardPlacement.edgeInset && leftOff.maxX == 400)
        #expect(FlowCardPlacement.countLabel(7) == "7 screens")
    }

    @Test func openingACardIsOneUndoStep() async {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        let element = card(ids: store.ids)
        let right = BoardFactory.shape(.rectangle, rect: CGRect(x: 470, y: 100, width: 100, height: 100),
                                       style: BoardStyle(), ids: store.ids)
        store.edit { $0.append(element); $0.append(right) }
        let before = store.elements
        let model = PrototypeFlow.make(flow: flow, screens: screens)
        let map = FlowMapLayout.layout(flow: model, openSides: [], frameSize: CGSize(width: 390, height: 844))
        store.edit { FlowCardShift.setExpanded(true, cardID: element.id, mapSize: map.size, in: &$0, ids: store.ids) }
        #expect(store.document.element(id: right.id)?.x == 470 + Double(map.size.width) - 390)
        store.undo()
        #expect(store.elements == before)
        withExtendedLifetime(source) {}
    }

    @Test func playOnACardWakesItsShownScreen() async throws {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        var element = card(ids: store.ids)
        var state = try #require(FlowCardState(element: element))
        state.shown = "signup"
        state.write(to: &element)
        store.edit { $0.append(element) }
        let engine = FakeLiveEngine()
        let host = LiveScreenHost(store: store, engine: engine)
        let flows = [flow]
        let screens = screens
        host.screens = { screens }
        host.flowHome = { FlowCards.shownBoardScreenID(of: $0, flows: flows, screens: screens) }
        host.togglePlay(element.id)
        let session = try #require(host.session)
        for _ in 0..<200 where session.state != .live { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(session.boardScreenID == "ds-bbbb2")
        #expect(session.usingIt)
        #expect(engine.openedScreens == ["ds-bbbb2"])
        withExtendedLifetime(source) {}
    }
}
