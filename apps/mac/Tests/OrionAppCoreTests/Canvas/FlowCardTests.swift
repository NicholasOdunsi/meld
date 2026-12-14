import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct FlowCardTests {
    private let flowID = "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"

    private func rect(_ x: Double, _ y: Double, _ w: Double = 100, _ h: Double = 100, ids: BoardIDs) -> BoardElement {
        BoardFactory.shape(.rectangle, rect: CGRect(x: x, y: y, width: w, height: h), style: BoardStyle(), ids: ids)
    }

    @Test func aCardIsAFlowLinkedEmbeddable() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID.uppercased(), rect: CGRect(x: 10, y: 20, width: 390, height: 844), ids: ids)
        #expect(card.kind == .embeddable)
        #expect(card.id.hasPrefix("flow-"))
        #expect(card.link == "orion-flow://" + flowID)
        #expect(BoardFactory.flowID(fromLink: card.link) == flowID)
        #expect(BoardFactory.screenID(fromLink: card.link) == nil)
        let state = try #require(FlowCardState(element: card))
        #expect(state.flowID == flowID)
        #expect(state.expanded == false)
        #expect(state.openSides.isEmpty)
        #expect(state.shown == nil)
        #expect(state.foldedSize == CGSize(width: 390, height: 844))
    }

    @Test func onlyAUUIDIsAFlowID() {
        #expect(BoardFactory.flowID(fromLink: "orion-flow://not-a-uuid") == nil)
        #expect(BoardFactory.flowID(fromLink: "orion-screen://ds-1") == nil)
        #expect(BoardFactory.flowID(fromLink: nil) == nil)
        #expect(BoardFactory.flowID(fromLink: "orion-flow://0B9A6C1E-2F43-4C1D-9A51-0F1E2D3C4B5A") == flowID)
    }

    @Test func aCardSurvivesSavingAndLoading() throws {
        let ids = BoardIDs.counting(now: 1)
        var card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        var state = try #require(FlowCardState(element: card))
        state.openSides = ["signup"]
        state.shown = "signup"
        state.write(to: &card)
        let board = BoardDocument(elements: [card])
        let again = try BoardDocument.decode(try board.encoded())
        #expect(again == board)
        #expect(FlowCardState(element: try #require(again.elements.first)) == state)
    }

    @Test func writingKeepsOtherCustomData() throws {
        let ids = BoardIDs.counting(now: 1)
        var card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        card.customData?["future"] = .string("kept")
        var state = try #require(FlowCardState(element: card))
        state.expanded = true
        state.write(to: &card)
        #expect(card.customData?["future"] == .string("kept"))
        #expect(card.customData?[FlowCardState.expandedKey] == .bool(true))
    }

    @Test func expandingMovesWhatIsToTheRightAndFoldingMovesItBack() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        let right = rect(470, 100, ids: ids)
        let below = rect(0, 2000, ids: ids)
        let rightButAbove = rect(470, -500, ids: ids)
        let left = rect(-500, 0, ids: ids)
        let farBelowRight = rect(600, 1500, ids: ids)
        var deleted = rect(470, 200, ids: ids)
        deleted.isDeleted = true
        let original = [card, right, below, rightButAbove, left, farBelowRight, deleted]
        var elements = original

        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 1778), in: &elements, ids: ids)
        func x(_ id: String) -> Double { elements.first { $0.id == id }?.x ?? .nan }
        #expect(elements[0].width == 1599 && elements[0].height == 1778)
        #expect(FlowCardState(element: elements[0])?.expanded == true)
        #expect(x(right.id) == 470 + 1209)
        #expect(x(farBelowRight.id) == 600 + 1209, "it overlaps the card's new, taller span")
        #expect(x(below.id) == 0)
        #expect(x(rightButAbove.id) == 470)
        #expect(x(left.id) == -500)
        #expect(x(deleted.id) == 470)

        FlowCardShift.setExpanded(false, cardID: card.id, mapSize: .zero, in: &elements, ids: ids)
        #expect(elements[0].width == 390 && elements[0].height == 844)
        #expect(FlowCardState(element: elements[0])?.expanded == false)
        #expect(x(right.id) == 470)
        #expect(x(farBelowRight.id) == 600)
    }

    @Test func expandingTwiceDoesNothingMore() {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        let right = rect(470, 100, ids: ids)
        var elements = [card, right]
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        let once = elements
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        #expect(elements == once)
    }

    @Test func openingAChipGrowsAnOpenCardOnly() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        var elements = [card]
        FlowCardShift.setOpenSides(["signup"], cardID: card.id, mapSize: CGSize(width: 1599, height: 1778), in: &elements, ids: ids)
        #expect(FlowCardState(element: elements[0])?.openSides.isEmpty == true, "a folded card ignores chips")
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        FlowCardShift.setOpenSides(["signup"], cardID: card.id, mapSize: CGSize(width: 1599, height: 1778), in: &elements, ids: ids)
        #expect(FlowCardState(element: elements[0])?.openSides == ["signup"])
        #expect(elements[0].height == 1778)
    }

    @Test func showingAScreenFoldsTheCardOntoIt() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        let right = rect(470, 100, ids: ids)
        var elements = [card, right]
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        FlowCardShift.show("signup", cardID: card.id, in: &elements, ids: ids)
        let state = try #require(FlowCardState(element: elements[0]))
        #expect(state.shown == "signup")
        #expect(state.expanded == false)
        #expect(elements[0].width == 390)
        #expect(elements[1].x == 470)
    }

    @Test func choosingAScreenLeavesTheMapOpen() throws {
        let ids = BoardIDs.counting(now: 1)
        let card = BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        var elements = [card]
        FlowCardShift.setExpanded(true, cardID: card.id, mapSize: CGSize(width: 1599, height: 892), in: &elements, ids: ids)
        FlowCardShift.choose("signup", cardID: card.id, in: &elements, ids: ids)
        let state = try #require(FlowCardState(element: elements[0]))
        #expect(state.expanded)
        #expect(state.shown == "signup")
        #expect(elements[0].width == 1599)
        FlowCardShift.setExpanded(false, cardID: card.id, mapSize: .zero, in: &elements, ids: ids)
        FlowCardShift.choose("welcome", cardID: card.id, in: &elements, ids: ids)
        #expect(FlowCardState(element: elements[0])?.shown == "signup")
        #expect(FlowCardState(element: elements[0])?.expanded == false)
    }
}
