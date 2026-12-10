import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct BoardCircleTests {
    private func board() throws -> BoardDocument {
        try BoardDocument.decode(Data(BoardFixtures.webBoard.utf8))
    }

    private func element(
        _ id: String, _ type: String,
        x: Double = 0, y: Double = 0, width: Double = 80, height: Double = 40,
        fields extra: [String: BoardValue] = [:]
    ) -> BoardElement {
        var fields: [String: BoardValue] = [
            "x": .numeric(x), "y": .numeric(y), "width": .numeric(width), "height": .numeric(height),
        ]
        for (key, value) in extra { fields[key] = value }
        return BoardElement(id: id, type: type, fields: fields)
    }

    private func binding(_ id: String) -> BoardValue {
        .object(["elementId": .string(id), "focus": .int(0), "gap": .int(4)])
    }

    private func ids(_ things: [CircledThing]) -> [String] {
        things.map { thing in
            switch thing.kind {
            case .shape(let id): id
            case .screen(let id): id
            case .starPreview(let taskID): taskID
            case .pageElement: ""
            }
        }
    }

    @Test func signInCircleRanksTheLabelAboveItsRectangle() throws {
        let elements = try board().elements
        let hit = BoardCircle.shapes(in: CGRect(x: 100, y: 80, width: 240, height: 120), elements: elements)
        #expect(hit.map(\.description) == [
            "text \u{201C}Sign in\u{201D}",
            "a rectangle labelled \u{201C}Sign in\u{201D}",
        ])
        #expect(ids(hit) == ["text-1", "rect-1"])
    }

    @Test func starCirclePutsTheAreaAboveTheDrawingInsideIt() throws {
        let elements = try board().elements
        let hit = BoardCircle.shapes(in: CGRect(x: 560, y: 200, width: 960, height: 640), elements: elements)
        #expect(hit.map(\.description) == [
            "the \u{201C}Login flow\u{201D} area",
            "a drawing",
        ])
        #expect(hit.map(\.kind) == [
            .starPreview(taskID: "0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a"),
            .shape(id: "pen-1"),
        ])
    }

    @Test func aTightCircleOnThePenStillNamesTheStarFirst() throws {
        let elements = try board().elements
        let hit = BoardCircle.shapes(in: CGRect(x: 590, y: 290, width: 50, height: 40), elements: elements)
        #expect(ids(hit) == ["0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a", "pen-1"])
    }

    @Test func screenCircleUsesTheScreenIdWhenTheElementHasNoName() throws {
        let elements = try board().elements
        let hit = BoardCircle.shapes(in: CGRect(x: -600, y: 0, width: 390, height: 844), elements: elements)
        let screen = try #require(hit.first)
        #expect(hit.count == 1)
        #expect(screen.kind == .screen(id: "ds-1f2e3d4c-5b6a-4789-8abc-def012345678"))
        #expect(screen.description == "the screen \u{201C}ds-1f2e3d4c-5b6a-4789-8abc-def012345678\u{201D}")
    }

    @Test func descriptionsOnTheFixtureBoard() throws {
        let elements = try board().elements
        let named: (String) throws -> String = { id in
            let element = try #require(elements.first { $0.id == id })
            return BoardCircle.describe(element, in: elements)
        }
        #expect(try named("rect-1") == "a rectangle labelled \u{201C}Sign in\u{201D}")
        #expect(try named("text-1") == "text \u{201C}Sign in\u{201D}")
        #expect(try named("arrow-1") == "an arrow from a rectangle labelled \u{201C}Sign in\u{201D} to an open end")
        #expect(try named("pen-1") == "a drawing")
        #expect(try named("star-section-0b9a6c1e-2f43-4c1d-9a51-0f1e2d3c4b5a") == "the \u{201C}Login flow\u{201D} area")
        #expect(try named("tri-1") == "a triangle")
        #expect(try named("magic-1") == "a magicframe")
    }

    @Test func namesEachKind() {
        let picture = element("pic", "image")
        let pen = element("pen", "freedraw")
        let diamond = element("gem", "diamond")
        let label = element("gem-label", "text", fields: ["text": .string("Choose"), "containerId": .string("gem")])
        let ellipse = element("orb", "ellipse")
        let open = element("open", "line", fields: ["points": .array([
            .array([.int(0), .int(0)]), .array([.int(30), .int(0)]),
        ])])
        let closed = element("closed", "line", fields: ["points": .array([
            .array([.int(0), .int(0)]), .array([.int(10), .int(-10)]),
            .array([.int(20), .int(0)]), .array([.int(0), .int(0)]),
        ])])
        let named = element("screen", "embeddable", fields: [
            "link": .string("orion-screen://ds-login"), "name": .string("Login"),
        ])
        let elements = [picture, pen, diamond, label, ellipse, open, closed, named]
        #expect(BoardCircle.describe(picture, in: elements) == "a picture")
        #expect(BoardCircle.describe(pen, in: elements) == "a drawing")
        #expect(BoardCircle.describe(diamond, in: elements) == "a diamond labelled \u{201C}Choose\u{201D}")
        #expect(BoardCircle.describe(ellipse, in: elements) == "an ellipse")
        #expect(BoardCircle.describe(open, in: elements) == "a line")
        #expect(BoardCircle.describe(closed, in: elements) == "a triangle")
        #expect(BoardCircle.describe(named, in: elements) == "the screen \u{201C}Login\u{201D}")
        #expect(BoardCircle.shapes(in: CGRect(x: 0, y: 0, width: 10, height: 10), elements: [named]).map(\.kind) == [
            .screen(id: "ds-login"),
        ])
    }

    @Test func textKeepsTheFirstSixtyCharactersAndTheFirstLabel() {
        let long = String(repeating: "a", count: 70)
        let text = element("t", "text", fields: ["text": .string(long)])
        #expect(BoardCircle.describe(text, in: [text]) == "text \u{201C}\(String(repeating: "a", count: 60))\u{201D}")

        let shape = element("s", "rectangle")
        let first = element("a", "text", fields: ["text": .string("First"), "containerId": .string("s")])
        let second = element("b", "text", fields: ["text": .string("Second"), "containerId": .string("s")])
        #expect(BoardCircle.describe(shape, in: [shape, first, second]) == "a rectangle labelled \u{201C}First\u{201D}")
        var gone = first
        gone.isDeleted = true
        #expect(BoardCircle.describe(shape, in: [shape, gone, second]) == "a rectangle labelled \u{201C}Second\u{201D}")
    }

    @Test func anArrowNamesItsEndsOnce() {
        let box = element("box", "rectangle")
        let label = element("label", "text", fields: ["text": .string("Go"), "containerId": .string("box")])
        let inner = element("inner", "arrow", x: 80, fields: [
            "startBinding": binding("box"), "points": .array([.array([.int(0), .int(0)]), .array([.int(40), .int(0)])]),
        ])
        let outer = element("outer", "arrow", x: 120, fields: [
            "startBinding": binding("inner"), "endBinding": binding("box"),
            "points": .array([.array([.int(0), .int(0)]), .array([.int(40), .int(0)])]),
        ])
        let elements = [box, label, inner, outer]
        #expect(BoardCircle.describe(inner, in: elements) == "an arrow from a rectangle labelled \u{201C}Go\u{201D} to an open end")
        #expect(BoardCircle.describe(outer, in: elements) == "an arrow from an arrow to a rectangle labelled \u{201C}Go\u{201D}")
    }

    @Test func topmostFiveOverlapAndDeletedElementsAreLeftOut() {
        let stacked = (0..<6).map { element("e\($0)", "rectangle", width: 40, height: 40) }
        let area = CGRect(x: 0, y: 0, width: 30, height: 30)
        #expect(ids(BoardCircle.shapes(in: area, elements: stacked)) == ["e5", "e4", "e3", "e2", "e1"])
        var withoutTop = stacked
        withoutTop[5].isDeleted = true
        #expect(ids(BoardCircle.shapes(in: area, elements: withoutTop)) == ["e4", "e3", "e2", "e1", "e0"])
        let elsewhere = element("far", "rectangle", x: 500, y: 500)
        #expect(BoardCircle.shapes(in: area, elements: [stacked[0], elsewhere]).map(\.kind) == [.shape(id: "e0")])
        #expect(BoardCircle.shapes(in: CGRect(x: 0, y: 0, width: 0, height: 10), elements: stacked).isEmpty)
    }
}
