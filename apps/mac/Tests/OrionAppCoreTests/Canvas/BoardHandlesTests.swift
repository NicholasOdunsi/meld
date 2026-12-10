import CoreGraphics
import Testing
@testable import OrionAppCore

struct BoardHandlesTests {
    private let box = CGRect(x: 0, y: 0, width: 100, height: 50)

    @Test func edgesSayWhichWayTheyDrag() {
        #expect(BoardHandle.left.resizeAxis == .horizontal)
        #expect(BoardHandle.top.resizeAxis == .vertical)
        #expect(BoardHandle.topLeft.resizeAxis == .diagonalDown)
        #expect(BoardHandle.topRight.resizeAxis == .diagonalUp)
    }

    @Test func positionsAndHits() {
        #expect(BoardHandles.position(.bottomRight, of: box) == CGPoint(x: 100, y: 50))
        #expect(BoardHandles.position(.top, of: box) == CGPoint(x: 50, y: 0))
        #expect(BoardHandles.hit(CGPoint(x: 99, y: 52), rect: box, radius: 6) == .bottomRight)
        #expect(BoardHandles.hit(CGPoint(x: 50, y: 25), rect: box, radius: 6) == nil)
    }

    @Test func resizingMovesOnlyTheGrabbedEdges() {
        #expect(BoardHandles.resized(box, handle: .right, to: CGPoint(x: 150, y: 999), keepAspect: false) == CGRect(x: 0, y: 0, width: 150, height: 50))
        #expect(BoardHandles.resized(box, handle: .topLeft, to: CGPoint(x: 20, y: 10), keepAspect: false) == CGRect(x: 20, y: 10, width: 80, height: 40))
        #expect(BoardHandles.resized(box, handle: .left, to: CGPoint(x: 140, y: 0), keepAspect: false) == CGRect(x: 100, y: 0, width: 40, height: 50))
    }

    @Test func shiftKeepsTheShape() {
        let result = BoardHandles.resized(box, handle: .bottomRight, to: CGPoint(x: 200, y: 60), keepAspect: true)
        #expect(result == CGRect(x: 0, y: 0, width: 200, height: 100))
    }

    @Test func neverCollapses() {
        let result = BoardHandles.resized(box, handle: .right, to: CGPoint(x: 0, y: 0), keepAspect: false)
        #expect(result.width >= 1)
    }
}
