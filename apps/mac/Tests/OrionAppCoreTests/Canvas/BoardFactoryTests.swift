import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct BoardFactoryTests {
    private let ids = BoardIDs.counting(now: 1_700_000_000_000)

    @Test func toolsMatchTheWebDock() {
        #expect(BoardTool.allCases.map(\.shortcut) == ["V", "H", "F", "P", "R", "O", "Y", "D", "L", "A", "T", "9", "E"])
        #expect(BoardTool.forShortcut("r") == .rectangle)
        #expect(BoardTool.forShortcut("y") == .triangle)
        #expect(BoardTool.forShortcut("z") == nil)
        #expect(BoardTool.shapeTools == [.rectangle, .ellipse, .triangle, .diamond, .line, .arrow])
    }

    @Test func countingIdsAreDeterministic() {
        let ids = BoardIDs.counting(now: 5)
        #expect(ids.makeID() == "id-1")
        #expect(ids.makeID() == "id-2")
        #expect(ids.makeNonce() == 1)
        #expect(ids.nowMilliseconds() == 5)
    }

    @Test func rectangleHasEveryExcalidrawBaseField() {
        let e = BoardFactory.shape(.rectangle, rect: CGRect(x: 30, y: 40, width: -20, height: 10), style: BoardStyle(), ids: ids)
        #expect(e.kind == .rectangle)
        #expect(e.x == 10 && e.y == 40 && e.width == 20 && e.height == 10)
        for key in ["angle", "strokeColor", "backgroundColor", "fillStyle", "strokeWidth", "strokeStyle", "roughness",
                    "opacity", "groupIds", "frameId", "roundness", "seed", "version", "versionNonce", "isDeleted",
                    "boundElements", "updated", "link", "locked"] {
            #expect(e[key] != nil, "missing \(key)")
        }
        #expect(e["roughness"] == .int(0))
        #expect(e.roundness == 3)
    }

    @Test func triangleIsAClosedLineAnchoredBottomLeft() {
        let e = BoardFactory.triangle(rect: CGRect(x: 0, y: 0, width: 120, height: 90), style: BoardStyle(), ids: ids)
        #expect(e.kind == .line)
        #expect(e.x == 0 && e.y == 90)
        #expect(e.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 60, y: -90), BoardPoint(x: 120, y: 0), BoardPoint(x: 0, y: 0)])
        #expect(BoardGeometry.isClosedLine(e))
        #expect(e["polygon"] == .bool(true))
    }

    @Test func arrowGoesFromTo() {
        let e = BoardFactory.linear(.arrow, from: CGPoint(x: 10, y: 10), to: CGPoint(x: -20, y: 50), style: BoardStyle(), ids: ids)
        #expect(e.x == 10 && e.y == 10)
        #expect(e.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: -30, y: 40)])
        #expect(e.width == 30 && e.height == 40)
        #expect(e["endArrowhead"] == .string("arrow"))
        #expect(e["startArrowhead"] == .null)
    }

    @Test func penStrokeIsRelativeToItsFirstPoint() {
        let e = BoardFactory.freedraw(points: [CGPoint(x: 5, y: 5), CGPoint(x: 15, y: 0), CGPoint(x: 25, y: 10)], style: BoardStyle(), ids: ids)
        #expect(e.x == 5 && e.y == 5)
        #expect(e.points.last == BoardPoint(x: 20, y: 5))
        #expect(e.width == 20 && e.height == 10)
    }

    @Test func textImageFrameAndScreen() {
        let text = BoardFactory.text("Hello", at: CGPoint(x: 1, y: 2), size: CGSize(width: 50, height: 25), style: BoardStyle(), ids: ids)
        #expect(text.text == "Hello" && text["originalText"] == .string("Hello") && text.fontFamily == 5)
        let item = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF") ?? UUID()
        let image = BoardFactory.image(libraryItemID: item, rect: CGRect(x: 0, y: 0, width: 10, height: 10), ids: ids)
        #expect(image.customData?["orionLibraryItemId"] == .string("6f9619ff-8b86-d011-b42d-00c04fc964ff"))
        #expect(image["fileId"] == .string("6f9619ff-8b86-d011-b42d-00c04fc964ff"))
        #expect(image["status"] == .string("saved"))
        let frame = BoardFactory.frame(rect: CGRect(x: 0, y: 0, width: 960, height: 640), name: "Login", ids: ids)
        #expect(frame.kind == .frame && frame.name == "Login")
        let screen = BoardFactory.screenFrame(screenID: "ds-abc", rect: CGRect(x: 0, y: 0, width: 390, height: 844), ids: ids)
        #expect(screen.link == "orion-screen://ds-abc")
        #expect(BoardFactory.screenID(fromLink: screen.link) == "ds-abc")
        #expect(BoardFactory.screenID(fromLink: "https://x") == nil)
        #expect(BoardFactory.screenID(fromLink: "orion-screen://Bad") == nil)
    }

    @Test func controlsMatchTheWebPanel() {
        let rect = BoardFactory.shape(.rectangle, rect: .zero, style: BoardStyle(), ids: ids)
        #expect(BoardControls.applicable(to: rect) == BoardControls(panel: true, fill: true, stroke: true, thickness: true, style: true, corners: true, opacity: true, fontSize: false))
        let arrow = BoardFactory.linear(.arrow, from: .zero, to: CGPoint(x: 1, y: 1), style: BoardStyle(), ids: ids)
        #expect(BoardControls.applicable(to: arrow).fill == false)
        let triangle = BoardFactory.triangle(rect: CGRect(x: 0, y: 0, width: 9, height: 9), style: BoardStyle(), ids: ids)
        #expect(BoardControls.applicable(to: triangle).fill == true)
        let text = BoardFactory.text("a", at: .zero, size: .zero, style: BoardStyle(), ids: ids)
        #expect(BoardControls.applicable(to: text) == BoardControls(panel: true, fill: false, stroke: true, thickness: false, style: false, corners: false, opacity: true, fontSize: true))
        let frame = BoardFactory.frame(rect: .zero, name: "F", ids: ids)
        #expect(BoardControls.applicable(to: frame).panel == false)
    }
}
