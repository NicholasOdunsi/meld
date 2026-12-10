import Testing
@testable import OrionAppCore

struct BoardCursorPlanTests {
    private func kind(
        _ tool: BoardTool = .select, space: Bool = false, drag: BoardCursorDrag = .none, handle: BoardHandle? = nil
    ) -> BoardCursorKind {
        BoardCursorPlan.kind(tool: tool, spaceHeld: space, drag: drag, handle: handle)
    }

    @Test func selectOverEmptyBoardIsAnArrow() {
        #expect(kind() == .arrow)
    }

    @Test func drawingToolsGetACrosshairAndTextGetsAnIBeam() {
        for tool in [BoardTool.frame, .pen, .rectangle, .ellipse, .triangle, .diamond, .line, .arrow, .image, .eraser] {
            #expect(kind(tool) == .crosshair)
        }
        #expect(kind(.text) == .iBeam)
    }

    @Test func handToolAndSpaceShowAnOpenHand() {
        #expect(kind(.hand) == .openHand)
        #expect(kind(.select, space: true) == .openHand)
        #expect(kind(.rectangle, space: true) == .openHand)
        #expect(kind(.text, space: true) == .openHand)
    }

    @Test func panningShowsAClosedHandWhoeverStartedIt() {
        #expect(kind(.hand, drag: .panning) == .closedHand)
        #expect(kind(.select, space: true, drag: .panning) == .closedHand)
        // Space let go mid-pan: the pan goes on, so the hand stays closed.
        #expect(kind(.select, space: false, drag: .panning) == .closedHand)
    }

    @Test func movingKeepsAClosedHandForTheWholeDrag() {
        #expect(kind(.select, drag: .moving) == .closedHand)
        #expect(kind(.select, drag: .moving, handle: .top) == .closedHand)
    }

    @Test func eachHandleHasItsResizeCursorOnHover() {
        for handle in BoardHandle.allCases {
            #expect(kind(handle: handle) == .resize(handle))
        }
    }

    @Test func handlesOnlyCountForTheSelectTool() {
        #expect(kind(.rectangle, handle: .left) == .crosshair)
        #expect(kind(.hand, handle: .left) == .openHand)
        #expect(kind(.select, space: true, handle: .left) == .openHand)
    }

    @Test func resizeKeepsItsCursorForTheWholeDragWhateverIsUnderThePointer() {
        #expect(kind(drag: .resizing(.bottomRight), handle: nil) == .resize(.bottomRight))
        #expect(kind(drag: .resizing(.bottomRight), handle: .top) == .resize(.bottomRight))
        #expect(kind(.select, space: true, drag: .resizing(.left)) == .resize(.left))
    }

    @Test func marqueeAndCreateDragsKeepTheToolCursor() {
        #expect(kind(.select, drag: .other, handle: .top) == .arrow)
        #expect(kind(.rectangle, drag: .other) == .crosshair)
        #expect(kind(.text, drag: .other) == .iBeam)
    }
}
