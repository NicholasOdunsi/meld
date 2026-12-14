import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct DesignVersionRefreshTests {
    private let screenID = "eb27f3bd-446c-4963-b2fb-d11cf1046626"
    private let flowID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    private let oldVersion = "11111111-1111-4111-8111-111111111111"
    private let newVersion = "c0b43076-2222-4222-8222-222222222222"

    private var screen: StreamScreen {
        StreamScreen(id: screenID, name: "Choose a vibe", state: .built, versionID: oldVersion,
                     formFactor: "mobile", createdAt: .distantPast, updating: false, screenKey: "choose-vibe")
    }

    private var flow: StreamFlow {
        StreamFlow(id: flowID, name: "Picnic Onboarding", kind: .design, status: .ready, starID: nil, plan: FlowPlan(
            screens: [
                .init(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil),
                .init(key: "choose-vibe", name: "Choose a vibe", role: .main, from: nil, purpose: nil, samplePath: nil),
            ],
            links: [.init(from: "welcome", to: "choose-vibe", label: "Next")]))
    }

    private func card(shown: String?, expanded: Bool, ids: BoardIDs) -> BoardElement {
        var element = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        if var state = FlowCardState(element: element) {
            state.shown = shown
            state.expanded = expanded
            state.write(to: &element)
        }
        return element
    }

    @Test func aFoldedCardMovesToTheEditedScreenAndOldPagesReopen() {
        let ids = BoardIDs.counting(now: 1)
        let board = DesignVersionRefresh.boardScreenID(for: screenID)
        let decision = DesignVersionRefresh.decide(
            screenID: screenID, versionID: newVersion, screens: [screen], flows: [flow],
            elements: [card(shown: nil, expanded: false, ids: ids)],
            pages: [
                .init(boardScreenID: board, loadedVersionID: oldVersion),
                .init(boardScreenID: board, loadedVersionID: newVersion),
                .init(boardScreenID: board, loadedVersionID: nil),
                .init(boardScreenID: "ds-other", loadedVersionID: oldVersion),
            ])
        #expect(decision.replaceVersion)
        #expect(decision.reopen == [board])
        #expect(decision.reveal?.key == "choose-vibe")
        #expect(decision.reveal?.changeShown == true)
        #expect(decision.highlightCardID == decision.reveal?.cardID)
    }

    @Test func aCardAlreadyShowingTheScreenOnlyHighlights() {
        let ids = BoardIDs.counting(now: 1)
        let element = card(shown: "choose-vibe", expanded: false, ids: ids)
        let current = screen.with(versionID: newVersion)
        let decision = DesignVersionRefresh.decide(
            screenID: screenID, versionID: newVersion, screens: [current], flows: [flow],
            elements: [element], pages: [])
        #expect(decision.replaceVersion == false)
        #expect(decision.reopen.isEmpty)
        #expect(decision.reveal?.changeShown == false)
        #expect(decision.highlightCardID == element.id)
    }

    @Test func anOpenMapStaysOpenAndStillHighlights() {
        let ids = BoardIDs.counting(now: 1)
        let element = card(shown: "welcome", expanded: true, ids: ids)
        let decision = DesignVersionRefresh.decide(
            screenID: screenID, versionID: newVersion, screens: [screen], flows: [flow],
            elements: [element], pages: [])
        #expect(decision.reveal == nil)
        #expect(decision.highlightCardID == element.id)
    }

    @Test func aStaleSnapshotKeepsThePromotedVersionUntilItCatchesUp() throws {
        let pin = DesignVersionRefresh.VersionPin(screenID: screenID, previous: oldVersion, promoted: newVersion)
        let stale = try snapshot(version: oldVersion)
        let held = DesignVersionRefresh.apply([pin], to: stale)
        #expect(held.snapshot.screens.first?.versionID == newVersion)
        #expect(held.pins == [pin])

        let caughtUp = DesignVersionRefresh.apply(held.pins, to: try snapshot(version: newVersion))
        #expect(caughtUp.snapshot.screens.first?.versionID == newVersion)
        #expect(caughtUp.pins.isEmpty)

        let restored = DesignVersionRefresh.apply([pin], to: try snapshot(version: "restored-version"))
        #expect(restored.snapshot.screens.first?.versionID == "restored-version")
        #expect(restored.pins.isEmpty)
    }

    @Test func aPinWaitsWhenTheScreenHasNotArrived() throws {
        let pin = DesignVersionRefresh.VersionPin(screenID: screenID, previous: oldVersion, promoted: newVersion)
        let empty = try #require(StreamSnapshot.decode([
            "roomId": "room", "projectId": "p", "currentUserName": "Ada", "send": ["canSend": true],
        ]))
        let held = DesignVersionRefresh.apply([pin], to: empty)
        #expect(held.snapshot.screens.isEmpty)
        #expect(held.pins == [pin])
    }

    private func snapshot(version: String) throws -> StreamSnapshot {
        try #require(StreamSnapshot.decode([
            "roomId": "room", "projectId": "p", "currentUserName": "Ada", "send": ["canSend": true],
            "screens": [[
                "id": screenID, "name": "Choose a vibe", "state": "built", "versionId": version,
                "createdAt": "2026-12-14T12:00:00Z", "screenKey": "choose-vibe",
            ]],
        ]))
    }
}
