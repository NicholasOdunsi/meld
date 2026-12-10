import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardInteractionSelectTests {
    /// BoardStore holds its source weakly. The fake has to stay in a local for the whole test,
    /// or saves after an edit go nowhere.
    private func ready() async throws -> (BoardStore, BoardInteraction, FakeBoardSource) {
        let source = FakeBoardSource()
        source.readResult = .ok(revision: 1, document: try BoardDocument.decode(Data(BoardTestBoard.json.utf8)))
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        store.viewSize = CGSize(width: 800, height: 600)
        return (store, BoardInteraction(store: store), source)
    }

    @Test func clickSelectsAndDragMoves() async throws {
        let (store, interaction, source) = try await ready()
        defer { withExtendedLifetime(source) {} }
        interaction.mouseDown(at: CGPoint(x: 50, y: 50), modifiers: [], clickCount: 1)
        #expect(store.selection == ["a"])
        interaction.mouseDragged(to: CGPoint(x: 70, y: 60), modifiers: [])
        interaction.mouseUp(at: CGPoint(x: 70, y: 60), modifiers: [])
        #expect(store.document.element(id: "a")?.x == 30)
        store.undo()
        #expect(store.document.element(id: "a")?.x == 10)
    }

    @Test func emptyDragDrawsAMarquee() async throws {
        let (store, interaction, source) = try await ready()
        defer { withExtendedLifetime(source) {} }
        interaction.mouseDown(at: CGPoint(x: 0, y: 0), modifiers: [], clickCount: 1)
        interaction.mouseDragged(to: CGPoint(x: 400, y: 400), modifiers: [])
        #expect(store.marquee != nil)
        interaction.mouseUp(at: CGPoint(x: 400, y: 400), modifiers: [])
        #expect(store.selection == ["a", "b"])
        #expect(store.marquee == nil)
    }

    @Test func handleDragResizes() async throws {
        let (store, interaction, source) = try await ready()
        defer { withExtendedLifetime(source) {} }
        store.select(["a"])
        // "a" is x 10…110, y 10…110; its bottom-right handle sits 4pt outside the box.
        // The bottom-right edge follows the pointer: x 10…210, y 10…160.
        interaction.mouseDown(at: CGPoint(x: 114, y: 114), modifiers: [], clickCount: 1)
        interaction.mouseDragged(to: CGPoint(x: 210, y: 160), modifiers: [])
        interaction.mouseUp(at: CGPoint(x: 210, y: 160), modifiers: [])
        let a = try #require(store.document.element(id: "a"))
        #expect(a.width == 200 && a.height == 150)
    }

    @Test func shiftClickToggles() async throws {
        let (store, interaction, source) = try await ready()
        defer { withExtendedLifetime(source) {} }
        interaction.mouseDown(at: CGPoint(x: 50, y: 50), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 50, y: 50), modifiers: [])
        interaction.mouseDown(at: CGPoint(x: 250, y: 250), modifiers: .shift, clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 250, y: 250), modifiers: .shift)
        #expect(store.selection == ["a", "b"])
    }

    @Test func deleteAndDuplicate() async throws {
        let (store, interaction, source) = try await ready()
        defer { withExtendedLifetime(source) {} }
        store.select(["a"])
        interaction.duplicateSelection()
        #expect(store.elements.count == 3)
        interaction.deleteSelection()
        #expect(store.elements.count == 2)
        interaction.selectAll()
        #expect(store.selection.count == 2)
    }
}

enum BoardTestBoard {
    static let json = #"""
    {"version":1,"elements":[
    {"id":"a","type":"rectangle","x":10,"y":10,"width":100,"height":100,"backgroundColor":"#ff0000","strokeWidth":2},
    {"id":"b","type":"rectangle","x":200,"y":200,"width":100,"height":100,"backgroundColor":"#00ff00","strokeWidth":2}
    ],"screens":[]}
    """#
}
