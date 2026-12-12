import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct BoardCornersTests {
    private let ids = BoardIDs.counting(now: 9)

    private func rectangle(_ roundness: String, width: Int = 240, height: Int = 120) throws -> BoardElement {
        let json = #"{"id":"r","type":"rectangle","x":0,"y":0,"width":\#(width),"height":\#(height),"roundness":\#(roundness)}"#
        return try JSONDecoder().decode(BoardElement.self, from: Data(json.utf8))
    }

    @Test func squareIsZeroAndAnyRadiusIsRounded() throws {
        var element = try rectangle("null")
        #expect(BoardCorners.radius(of: element) == 0)
        element.setCornerRadius(12)
        #expect(element.roundness == 3)
        #expect(BoardCorners.radius(of: element) == 12)
        element.setCornerRadius(0)
        #expect(element.roundness == nil)
        #expect(element.raw["roundness"] == .null)
        #expect(BoardCorners.radius(of: element) == 0)
    }

    @Test func aRadiusIsWrittenAsExcalidrawsOwnRoundnessValue() throws {
        var element = try rectangle("null")
        element.setCornerRadius(12)
        #expect(element.raw["roundness"] == .object(["type": .int(3), "value": .int(12)]))
    }

    @Test func theDefaultRadiusIsWrittenAsPlainRounded() throws {
        var element = try rectangle("null")
        element.setCornerRadius(32)
        #expect(element.raw["roundness"] == .object(["type": .int(3)]))
        #expect(BoardCorners.radius(of: element) == 32)
    }

    @Test func aRoundedShapeWithoutAValueShowsTheDefault() throws {
        #expect(BoardCorners.radius(of: try rectangle(#"{"type":3}"#)) == 32)
        #expect(BoardCorners.radius(of: try rectangle(#"{"type":3,"value":8}"#)) == 8)
    }

    @Test func proportionalCornersShowWhatTheyDraw() throws {
        #expect(BoardCorners.radius(of: try rectangle(#"{"type":2}"#, width: 200, height: 80)) == 20)
        #expect(BoardCorners.radius(of: try rectangle(#"{"type":1}"#, width: 200, height: 80)) == 20)
    }

    @Test func valuesAreClampedAndRounded() throws {
        var element = try rectangle("null")
        element.setCornerRadius(999)
        #expect(BoardCorners.radius(of: element) == 200)
        element.setCornerRadius(-4)
        #expect(element.roundness == nil)
        element.setCornerRadius(.nan)
        #expect(element.roundness == nil)
        element.setCornerRadius(5.4)
        #expect(BoardCorners.radius(of: element) == 5)
        #expect(BoardCorners.clamped(.infinity) == 0)
    }

    @Test func drawnRadiusNeverPassesAQuarterOfTheShorterSide() throws {
        var element = try rectangle("null", width: 240, height: 120)
        let box = CGRect(x: 0, y: 0, width: 240, height: 120)
        #expect(BoardCorners.drawnRadius(of: element, in: box) == 0)
        element.setCornerRadius(12)
        #expect(BoardCorners.drawnRadius(of: element, in: box) == 12)
        element.setCornerRadius(100)
        #expect(BoardCorners.drawnRadius(of: element, in: box) == 30)
        let small = CGRect(x: 0, y: 0, width: 40, height: 40)
        element.setCornerRadius(32)
        #expect(BoardCorners.drawnRadius(of: element, in: small) == 10)
        #expect(BoardCorners.drawnRadius(of: try rectangle(#"{"type":2}"#, width: 200, height: 80), in: CGRect(x: 0, y: 0, width: 200, height: 80)) == 20)
    }

    @Test func theStyleChangeEditsRectanglesOnly() throws {
        let json = #"[{"id":"r","type":"rectangle","x":0,"y":0,"width":100,"height":50,"roundness":null},{"id":"e","type":"ellipse","x":0,"y":0,"width":100,"height":50,"roundness":null}]"#
        var elements = try JSONDecoder().decode([BoardElement].self, from: Data(json.utf8))
        BoardEditing.apply(.cornerRadius(16), to: ["r", "e"], in: &elements, ids: ids)
        #expect(BoardCorners.radius(of: elements[0]) == 16)
        #expect(elements[1].roundness == nil)
        BoardEditing.apply(.cornerRadius(0), to: ["r"], in: &elements, ids: ids)
        #expect(elements[0].roundness == nil)
    }

    @Test func newRectanglesGetTheRememberedRadius() {
        var style = BoardStyle()
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        #expect(BoardFactory.shape(.rectangle, rect: rect, style: style, ids: ids).raw["roundness"] == .object(["type": .int(3)]))
        style.cornerRadius = 8
        #expect(BoardFactory.shape(.rectangle, rect: rect, style: style, ids: ids).raw["roundness"] == .object(["type": .int(3), "value": .int(8)]))
        style.rounded = false
        #expect(BoardFactory.shape(.rectangle, rect: rect, style: style, ids: ids).roundness == nil)
    }
}
