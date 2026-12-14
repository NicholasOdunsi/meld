import AppKit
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
        // 390 points wide at 25%: still wider than the bar's floor, and 0.25 is above the zoom floor.
        let box = CGRect(x: 100, y: 200, width: 97.5, height: 211)
        let view = CGSize(width: 2000, height: 2000)
        #expect(FlowCardPlacement.header(forCard: box, in: view, zoom: 0.25) != nil)
        // Farther out, the bar hides unless the card is selected, even when the card is still wide.
        let wide = CGRect(x: 100, y: 200, width: 200, height: 400)
        #expect(FlowCardPlacement.header(forCard: wide, in: view, zoom: 0.1) == nil)
        #expect(FlowCardPlacement.header(forCard: wide, in: view, zoom: 0.1, selected: true) != nil)
        #expect(FlowCardPlacement.header(forCard: box, in: view, clearance: 10) == nil)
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

    @Test func clickingAScreenInAnOpenMapKeepsItOpenAndSelectsThatScreen() async throws {
        let (store, element, model, source) = await openMap()
        defer { withExtendedLifetime(source) {} }
        let width = store.document.element(id: element.id)?.width
        let host = LiveScreenHost(store: store, engine: FakeLiveEngine())
        FlowMapEditing.select("signup", cardID: element.id, flow: model, store: store)
        let state = try #require(cardState(element.id, in: store))
        #expect(state.expanded)
        #expect(state.shown == "signup")
        #expect(store.selection == [element.id])
        #expect(store.document.element(id: element.id)?.width == width)
        #expect(host.session == nil)
    }

    @Test func doubleClickingAMapScreenPlaysItAndALaterClickOnlySelects() async throws {
        let (store, element, model, source) = await openMap()
        defer { withExtendedLifetime(source) {} }
        let host = LiveScreenHost(store: store, engine: FakeLiveEngine())
        FlowMapEditing.play("signup", cardID: element.id, flow: model, store: store, live: host)
        let session = try #require(host.session)
        #expect(session.boardScreenID == "ds-bbbb2")
        #expect(session.usingIt)
        let opened = try #require(cardState(element.id, in: store))
        #expect(opened.expanded)
        #expect(store.selection == [element.id])
        FlowMapEditing.select("welcome", cardID: element.id, flow: model, store: store)
        #expect(host.session?.boardScreenID == "ds-bbbb2")
        #expect(host.session?.usingIt == true)
        let selected = try #require(cardState(element.id, in: store))
        #expect(selected.expanded)
        #expect(selected.shown == "welcome")
        FlowMapEditing.edit("welcome", cardID: element.id, flow: model, store: store, live: host)
        #expect(host.session?.boardScreenID == "ds-aaaa1")
        #expect(host.session?.usingIt == false)
    }

    @Test func anUnbuiltMapScreenDoesNothing() async throws {
        let (store, element, _, source) = await openMap()
        defer { withExtendedLifetime(source) {} }
        let unbuilt = PrototypeFlow(
            id: flowID, name: "Onboarding", kind: .design,
            main: [
                .init(key: "welcome", name: "Welcome", screenID: "AAAA1", samplePath: nil),
                .init(key: "later", name: "Later", screenID: nil, samplePath: nil),
            ],
            side: [], edges: [])
        let host = LiveScreenHost(store: store, engine: FakeLiveEngine())
        FlowMapEditing.edit("later", cardID: element.id, flow: unbuilt, store: store, live: host)
        let state = try #require(cardState(element.id, in: store))
        #expect(state.expanded)
        #expect(state.shown == nil)
        #expect(store.selection.isEmpty)
        #expect(host.session == nil)
    }

    @Test func foldEscapeAndAnEmptyClickCloseTheMap() async throws {
        let (store, element, _, source) = await openMap()
        defer { withExtendedLifetime(source) {} }
        let interaction = BoardInteraction(store: store)
        interaction.mouseDown(at: CGPoint(x: 20, y: 20), modifiers: [], clickCount: 1)
        #expect(cardState(element.id, in: store)?.expanded == true)

        interaction.mouseDown(at: CGPoint(x: 8000, y: 8000), modifiers: [], clickCount: 1)
        let folded = try #require(cardState(element.id, in: store))
        #expect(!folded.expanded)
        #expect(store.document.element(id: element.id)?.width == 390)

        expand(element.id, in: store)
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 53))
        #expect(interaction.keyDown(escape))
        #expect(cardState(element.id, in: store)?.expanded == false)

        expand(element.id, in: store)
        store.edit { FlowCardShift.setExpanded(false, cardID: element.id, mapSize: .zero, in: &$0, ids: store.ids) }
        #expect(cardState(element.id, in: store)?.expanded == false)
    }

    @Test func theScreenUnderThePointerIsTheOneWalyPointsAt() throws {
        let ids = BoardIDs.counting(now: 1)
        var element = card(ids: ids)
        var state = try #require(FlowCardState(element: element))
        state.expanded = true
        state.write(to: &element)
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: 100, y: 100), flows: [flow], screens: screens) == "aaaa1")
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: 700, y: 200), flows: [flow], screens: screens) == "bbbb2")
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: 500, y: 400), flows: [flow], screens: screens) == "aaaa1")
        state.shown = "signup"
        state.write(to: &element)
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: 500, y: 400), flows: [flow], screens: screens) == "bbbb2")
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: 100, y: 100), flows: [flow], screens: screens) == "aaaa1")
        state.expanded = false
        state.write(to: &element)
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: 700, y: 200), flows: [flow], screens: screens) == nil)
    }

    private func cardState(_ id: String, in store: BoardStore) -> FlowCardState? {
        store.document.element(id: id).flatMap(FlowCardState.init(element:))
    }

    private func openMap() async -> (BoardStore, BoardElement, PrototypeFlow, FakeBoardSource) {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "room", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        let element = card(ids: store.ids)
        store.edit { $0.append(element) }
        expand(element.id, in: store)
        let model = PrototypeFlow.make(flow: flow, screens: screens)
        return (store, element, model, source)
    }

    private func expand(_ cardID: String, in store: BoardStore) {
        let model = PrototypeFlow.make(flow: flow, screens: screens)
        let map = FlowMapLayout.layout(flow: model, openSides: [], frameSize: CGSize(width: 390, height: 844))
        store.edit { FlowCardShift.setExpanded(true, cardID: cardID, mapSize: map.size, in: &$0, ids: store.ids) }
    }

    @Test func aFoldedFlowCardCircleNamesTheScreenItShows() throws {
        var element = card(ids: BoardIDs.counting(now: 1))
        element.x = 40
        element.y = 60
        var state = try #require(FlowCardState(element: element))
        state.shown = "signup"
        state.write(to: &element)
        let circle = CGRect(x: 50, y: 80, width: 120, height: 90)
        let things = FlowCards.resolve(
            [CircledThing(kind: .shape(id: element.id), description: "an embeddable")],
            in: circle, elements: [element], flows: [flow], screens: screens)
        let thing = try #require(things.first)
        #expect(things.map(\.description) == ["the screen \u{201C}Sign up\u{201D}"])
        #expect(things.map(\.kind) == [.screen(id: "ds-bbbb2")])
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: 80, y: 100), flows: [flow], screens: screens) == "bbbb2")
        let chosen = WalyDesign.selectedScreen(
            circles: [WalyCircle(tool: .canvas, detail: thing.description, screenID: "bbbb2")],
            screens: screens)
        #expect(chosen?.id == "BBBB2")
    }

    @Test func anExpandedFlowMapCircleHitsTheScreensUnderIt() throws {
        var element = card(ids: BoardIDs.counting(now: 1))
        element.x = 100
        element.y = 40
        var state = try #require(FlowCardState(element: element))
        state.expanded = true
        state.shown = "welcome"
        state.write(to: &element)
        let model = PrototypeFlow.make(flow: flow, screens: screens)
        let map = FlowMapLayout.layout(flow: model, openSides: [], frameSize: state.foldedSize)
        element.width = Double(map.size.width)
        element.height = Double(map.size.height)
        let welcome = try #require(map.node("welcome")).rect.offsetBy(dx: element.x, dy: element.y)
        let signup = try #require(map.node("signup")).rect.offsetBy(dx: element.x, dy: element.y)
        let cardThing = CircledThing(kind: .shape(id: element.id), description: "an embeddable")

        let hit = FlowCards.resolve([cardThing], in: signup.insetBy(dx: 20, dy: 20),
                                    elements: [element], flows: [flow], screens: screens)
        #expect(hit.map(\.description) == ["the screen \u{201C}Sign up\u{201D}"])
        #expect(hit.map(\.kind) == [.screen(id: "ds-bbbb2")])
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: signup.midX, y: signup.midY),
                                         flows: [flow], screens: screens) == "bbbb2")

        let gap = CGRect(x: welcome.maxX + 8, y: welcome.minY + 30, width: 40, height: 40)
        let missed = FlowCards.resolve([cardThing], in: gap, elements: [element], flows: [flow], screens: screens)
        #expect(missed.map(\.description) == ["the screen \u{201C}Welcome\u{201D}"])
        #expect(FlowCards.designScreenID(of: element, at: CGPoint(x: gap.midX, y: gap.midY),
                                         flows: [flow], screens: screens) == "aaaa1")

        let both = FlowCards.resolve([cardThing], in: welcome.union(signup),
                                     elements: [element], flows: [flow], screens: screens)
        #expect(both.map(\.description) == [
            "the screen \u{201C}Welcome\u{201D}",
            "the screen \u{201C}Sign up\u{201D}",
        ])
    }
}
