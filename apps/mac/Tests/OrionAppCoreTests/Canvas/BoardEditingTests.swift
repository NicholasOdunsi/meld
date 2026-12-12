import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct BoardEditingTests {
    private let ids = BoardIDs.counting(now: 9)

    private func board() throws -> [BoardElement] {
        try BoardDocument.decode(Data(BoardFixtures.webBoard.utf8)).elements
    }

    private func find(_ id: String, _ elements: [BoardElement]) throws -> BoardElement {
        try #require(elements.first { $0.id == id })
    }

    @Test func expandingTakesGroupsFrameChildrenAndLabels() throws {
        let elements = try board()
        #expect(BoardEditing.expanded(["arrow-1"], in: elements) == ["arrow-1", "pen-1"])
        #expect(BoardEditing.expanded(["star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"], in: elements)
                == ["star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a", "pen-1"])
        #expect(BoardEditing.expanded(["rect-1"], in: elements) == ["rect-1", "text-1"])
    }

    @Test func movingCarriesLabelAndBendsBoundArrow() throws {
        var elements = try board()
        BoardEditing.move(["rect-1"], by: CGSize(width: 10, height: 5), in: &elements, ids: ids)
        let rect = try find("rect-1", elements)
        #expect(rect.x == 110 && rect.y == 85 && rect.version == 13)
        #expect(try find("text-1", elements).x == 160)
        let arrow = try find("arrow-1", elements)
        #expect(arrow.x == 350 && arrow.y == 145)
        #expect(arrow.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 150, y: 35.5)])
        #expect(arrow.width == 150 && arrow.height == 35.5)
        #expect(try find("magic-1", elements).version == 1)
    }

    @Test func resizeScalesLinesAndText() throws {
        var elements = try board()
        BoardEditing.resize("rect-1", to: CGRect(x: 0, y: 0, width: 100, height: 50), in: &elements, ids: ids)
        let rect = try find("rect-1", elements)
        #expect(rect.x == 0 && rect.width == 100 && rect.height == 50)
        BoardEditing.resize("tri-1", to: CGRect(x: 0, y: 400, width: 240, height: 60), in: &elements, ids: ids)
        let tri = try find("tri-1", elements)
        #expect(tri.x == 0 && tri.y == 460)
        #expect(tri.points == [BoardPoint(x: 0, y: 0), BoardPoint(x: 120, y: -60), BoardPoint(x: 240, y: 0), BoardPoint(x: 0, y: 0)])
        BoardEditing.resize("text-1", to: CGRect(x: 150, y: 127.5, width: 280, height: 50), in: &elements, ids: ids,
                            measureText: Self.measure)
        let text = try find("text-1", elements)
        #expect(text.fontSize == 40)
        // The box hugs the text at the new size, not the dragged rectangle.
        #expect(text.width == Self.measure(text).width && text.height == Self.measure(text).height)
        #expect(text.x == 150 && text.y == 127.5)
    }

    /// Stands in for the app's measurer: 1 em per letter wide, one line is `lineHeight` tall.
    private static func measure(_ element: BoardElement) -> CGSize {
        let lines = element.text.components(separatedBy: "\n")
        let longest = lines.map(\.count).max() ?? 0
        return CGSize(width: Double(longest) * element.fontSize, height: Double(lines.count) * element.fontSize * element.lineHeight)
    }

    @Test func resizedTextKeepsTheEdgeThatDidNotMove() throws {
        var elements = try board()
        // text-1 is 140x25 at (150, 127.5). Dragging the top-left corner out keeps the right and bottom edges.
        BoardEditing.resize("text-1", to: CGRect(x: 10, y: 77.5, width: 280, height: 75), in: &elements, ids: ids,
                            measureText: Self.measure)
        let text = try find("text-1", elements)
        #expect(text.fontSize == 60)
        #expect(text.x + text.width == 290 && text.y + text.height == 152.5)
        // A bottom-right drag keeps the top-left.
        BoardEditing.resize("text-1", to: CGRect(x: text.x, y: text.y, width: 100, height: 40), in: &elements, ids: ids,
                            measureText: Self.measure)
        let smaller = try find("text-1", elements)
        #expect(smaller.x == text.x && smaller.y == text.y)
    }

    @Test func fontSizeChangeRefitsTheBox() throws {
        var elements = try board()
        BoardEditing.apply(.fontSize(40), to: ["text-1"], in: &elements, ids: ids, measureText: Self.measure)
        let text = try find("text-1", elements)
        #expect(text.fontSize == 40)
        #expect(text.width == 280 && text.height == 50)
        // A label stays centred where it was (140x25 at 150,127.5 -> centre 220,140).
        #expect(text.x + text.width / 2 == 220 && text.y + text.height / 2 == 140)
    }

    @Test func fontFamilyChangeRefitsAndKeepsOnlyOfferedFonts() throws {
        var elements = try board()
        BoardEditing.apply(.fontFamily(BoardFont.mono.rawValue), to: ["text-1"], in: &elements, ids: ids,
                           measureText: { CGSize(width: $0.fontFamily == 3 ? 200 : 100, height: 25) })
        let text = try find("text-1", elements)
        #expect(text.fontFamily == 3)
        // Refit like a size change: a label stays centred (220, 140).
        #expect(text.width == 200 && text.x + text.width / 2 == 220 && text.y + text.height / 2 == 140)
        // Families the panel doesn't offer are ignored.
        BoardEditing.apply(.fontFamily(1), to: ["text-1"], in: &elements, ids: ids)
        #expect(try find("text-1", elements).fontFamily == 3)
        // Shapes have no font.
        let rectBefore = try find("rect-1", elements)
        BoardEditing.apply(.fontFamily(2), to: ["rect-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).version == rectBefore.version)
    }

    @Test func textAlignPlacesALabelAcrossItsShape() throws {
        var elements = try board()
        let rect = try find("rect-1", elements)
        BoardEditing.apply(.textAlign("left"), to: ["text-1"], in: &elements, ids: ids)
        var label = try find("text-1", elements)
        #expect(label.textAlign == "left" && label.x == rect.x + 5)
        BoardEditing.apply(.textAlign("right"), to: ["text-1"], in: &elements, ids: ids)
        label = try find("text-1", elements)
        #expect(label.x + label.width == rect.x + rect.width - 5)
        BoardEditing.apply(.textAlign("center"), to: ["text-1"], in: &elements, ids: ids)
        label = try find("text-1", elements)
        #expect(label.x + label.width / 2 == rect.x + rect.width / 2)
        BoardEditing.apply(.textAlign("justify"), to: ["text-1"], in: &elements, ids: ids)
        #expect(try find("text-1", elements).textAlign == "center")
    }

    @Test func newTextTakesTheRememberedFontAndAlignment() {
        var style = BoardStyle()
        #expect(BoardFactory.text("a", at: .zero, size: CGSize(width: 10, height: 10), style: style, ids: ids).fontFamily == 5)
        style.fontFamily = BoardFont.mono.rawValue
        style.textAlign = "right"
        let text = BoardFactory.text("a", at: .zero, size: CGSize(width: 10, height: 10), style: style, ids: ids)
        #expect(text.fontFamily == 3 && text.textAlign == "right")
    }

    @Test func deleteTakesLabelsAndClearsReferences() throws {
        var elements = try board()
        BoardEditing.delete(["rect-1", "star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"], in: &elements, ids: ids)
        #expect(!elements.contains { $0.id == "rect-1" || $0.id == "text-1" })
        #expect(try find("arrow-1", elements).startBinding == nil)
        #expect(try find("pen-1", elements).frameID == nil)
    }

    @Test func duplicateRemapsEverything() throws {
        var elements = try board()
        let copies = BoardEditing.duplicate(["rect-1"], in: &elements, ids: ids)
        #expect(copies.count == 1)
        let copyID = try #require(copies.first)
        let copy = try find(copyID, elements)
        #expect(copy.x == 116 && copy.y == 96)
        let label = try #require(elements.first { $0.containerID == copyID })
        #expect(label.text == "Sign in")
        #expect(copy.boundElements == [BoardBoundRef(id: label.id, type: "text")])
        #expect(elements.count == 10)
    }

    @Test func orderAndStyle() throws {
        var elements = try board()
        BoardEditing.bringToFront(["rect-1"], in: &elements)
        #expect(elements.last?.id == "rect-1")
        BoardEditing.sendToBack(["rect-1"], in: &elements)
        #expect(elements.first?.id == "rect-1")
        BoardEditing.apply(.fill("#ff0000"), to: ["rect-1", "arrow-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).backgroundColor == "#ff0000")
        #expect(try find("arrow-1", elements).backgroundColor == "transparent")
        BoardEditing.apply(.strokeWidth(40), to: ["rect-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).strokeWidth == 8)
        BoardEditing.apply(.rounded(false), to: ["rect-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).roundness == nil)
        BoardEditing.apply(.fontSize(4), to: ["text-1"], in: &elements, ids: ids)
        #expect(try find("text-1", elements).fontSize == 8)
    }

    @Test func framesAdoptWhatLandsInside() throws {
        var elements = try board()
        BoardEditing.assignFrames(["rect-1", "pen-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).frameID == nil)
        BoardEditing.move(["rect-1"], by: CGSize(width: 700, height: 300), in: &elements, ids: ids)
        BoardEditing.assignFrames(["rect-1"], in: &elements, ids: ids)
        #expect(try find("rect-1", elements).frameID == "star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a")
    }
}
