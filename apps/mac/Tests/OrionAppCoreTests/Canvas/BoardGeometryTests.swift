import CoreGraphics
import Testing
@testable import OrionAppCore

struct BoardGeometryTests {
    private func shape(_ type: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                       fill: String = "transparent", angle: Double = 0, points: [[Double]]? = nil, id: String = "s") -> BoardElement {
        var fields: [String: BoardValue] = [
            "x": .numeric(x), "y": .numeric(y), "width": .numeric(w), "height": .numeric(h),
            "backgroundColor": .string(fill), "angle": .numeric(angle), "strokeWidth": .int(2),
        ]
        if let points { fields["points"] = .array(points.map { .array($0.map(BoardValue.numeric)) }) }
        return BoardElement(id: id, type: type, fields: fields)
    }

    @Test func boxOfALineComesFromItsPoints() {
        let line = shape("line", 10, 20, 0, 0, points: [[0, 0], [30, -10], [50, 5]])
        #expect(BoardGeometry.box(of: line) == CGRect(x: 10, y: 10, width: 50, height: 15))
    }

    @Test func rotatedBoundsGrow() {
        let square = shape("rectangle", 0, 0, 100, 100, angle: .pi / 4)
        let bounds = BoardGeometry.bounds(of: square)
        #expect(abs(bounds.width - 141.421) < 0.01)
        #expect(abs(bounds.midX - 50) < 1e-9)
    }

    @Test func unfilledRectangleHitsOnlyNearItsEdge() {
        let rect = shape("rectangle", 0, 0, 100, 100)
        #expect(BoardGeometry.hitTest(CGPoint(x: 1, y: 50), rect, tolerance: 4))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 50, y: 50), rect, tolerance: 4))
        let filled = shape("rectangle", 0, 0, 100, 100, fill: "#ff0000")
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 50), filled, tolerance: 4))
    }

    @Test func ellipseAndDiamond() {
        let ellipse = shape("ellipse", 0, 0, 200, 100, fill: "#000000")
        #expect(BoardGeometry.hitTest(CGPoint(x: 100, y: 50), ellipse, tolerance: 2))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 5, y: 5), ellipse, tolerance: 2))
        let ring = shape("ellipse", 0, 0, 200, 100)
        #expect(BoardGeometry.hitTest(CGPoint(x: 200, y: 50), ring, tolerance: 2))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 100, y: 50), ring, tolerance: 2))
        let diamond = shape("diamond", 0, 0, 100, 100, fill: "#000000")
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 50), diamond, tolerance: 1))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 5, y: 5), diamond, tolerance: 1))
    }

    @Test func linesHitAlongTheirSegments() {
        let line = shape("arrow", 0, 0, 100, 0, points: [[0, 0], [100, 0]])
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 3), line, tolerance: 3))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 50, y: 10), line, tolerance: 3))
        let triangle = shape("line", 0, 100, 100, 100, fill: "#00ff00", points: [[0, 0], [50, -100], [100, 0], [0, 0]])
        #expect(BoardGeometry.isClosedLine(triangle))
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 60), triangle, tolerance: 1))
    }

    @Test func framesHitOnTheBorderOrTheirLabel() {
        let frame = shape("frame", 0, 0, 400, 300)
        #expect(BoardGeometry.hitTest(CGPoint(x: 0, y: 150), frame, tolerance: 4))
        #expect(BoardGeometry.hitTest(CGPoint(x: 20, y: -10), frame, tolerance: 4))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 200, y: 150), frame, tolerance: 4))
    }

    @Test func rotatedShapesHitInTheirOwnFrame() {
        let bar = shape("rectangle", 0, 45, 100, 10, fill: "#000000", angle: .pi / 2)
        #expect(BoardGeometry.hitTest(CGPoint(x: 50, y: 10), bar, tolerance: 0))
        #expect(!BoardGeometry.hitTest(CGPoint(x: 5, y: 50), bar, tolerance: 0))
    }

    @Test func topmostHitIsTheLastDrawn() {
        let below = shape("rectangle", 0, 0, 100, 100, fill: "#000000", id: "below")
        let above = shape("rectangle", 50, 50, 100, 100, fill: "#000000", id: "above")
        var deleted = shape("rectangle", 0, 0, 200, 200, fill: "#000000", id: "gone")
        deleted.isDeleted = true
        #expect(BoardGeometry.topmostHit(CGPoint(x: 60, y: 60), in: [below, above, deleted], tolerance: 2) == "above")
        #expect(BoardGeometry.topmostHit(CGPoint(x: 10, y: 10), in: [below, above], tolerance: 2) == "below")
        #expect(BoardGeometry.topmostHit(CGPoint(x: 500, y: 500), in: [below, above], tolerance: 2) == nil)
    }

    @Test func marqueeTakesWhollyInsideElements() {
        let a = shape("rectangle", 10, 10, 20, 20, id: "a")
        let b = shape("rectangle", 90, 90, 20, 20, id: "b")
        #expect(BoardGeometry.ids(inside: CGRect(x: 0, y: 0, width: 100, height: 100), of: [a, b]) == ["a"])
        #expect(BoardGeometry.bounds(of: [a, b]) == CGRect(x: 10, y: 10, width: 100, height: 100))
        #expect(BoardGeometry.bounds(of: []) == nil)
    }
}
