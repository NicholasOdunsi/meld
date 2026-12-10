import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardInteractionCreateTests {
    /// BoardStore holds its source weakly. The fake has to stay in this local for the whole test,
    /// or it is gone before open() and the board never loads.
    private func ready() async -> (BoardStore, BoardInteraction, FakeBoardSource) {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        store.viewSize = CGSize(width: 800, height: 600)
        return (store, BoardInteraction(store: store), source)
    }

    private func drag(_ interaction: BoardInteraction, from a: CGPoint, to b: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        interaction.mouseDown(at: a, modifiers: modifiers, clickCount: 1)
        interaction.mouseDragged(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), modifiers: modifiers)
        interaction.mouseDragged(to: b, modifiers: modifiers)
        interaction.mouseUp(at: b, modifiers: modifiers)
    }

    @Test func dragDrawsARectangleThenSelects() async throws {
        let (store, interaction, source) = await ready()
        defer { withExtendedLifetime(source) {} }
        store.tool = .rectangle
        drag(interaction, from: CGPoint(x: 10, y: 20), to: CGPoint(x: 110, y: 70))
        let element = try #require(store.elements.first)
        #expect(element.kind == .rectangle && element.x == 10 && element.width == 100 && element.height == 50)
        #expect(store.tool == .select)
        #expect(store.selection == [element.id])
        store.undo()
        #expect(store.elements.isEmpty)
    }

    @Test func shiftMakesASquareAndClickMakesDefault() async throws {
        let (store, interaction, source) = await ready()
        defer { withExtendedLifetime(source) {} }
        store.tool = .ellipse
        drag(interaction, from: .zero, to: CGPoint(x: 100, y: 40), modifiers: .shift)
        #expect(store.elements.last?.width == 100 && store.elements.last?.height == 100)
        store.tool = .triangle
        interaction.mouseDown(at: CGPoint(x: 300, y: 300), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 300, y: 300), modifiers: [])
        let triangle = try #require(store.elements.last)
        #expect(triangle.kind == .line && triangle.width == 120 && BoardGeometry.isClosedLine(triangle))
    }

    @Test func arrowAndPen() async throws {
        let (store, interaction, source) = await ready()
        defer { withExtendedLifetime(source) {} }
        store.tool = .arrow
        drag(interaction, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 50, y: 80))
        #expect(store.elements.last?.points.last == BoardPoint(x: 50, y: 80))
        store.tool = .pen
        drag(interaction, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 20, y: 20))
        #expect(store.elements.last?.kind == .freedraw)
        #expect((store.elements.last?.points.count ?? 0) >= 3)
        #expect(store.tool == .pen)
    }

    @Test func eraserRemovesWhatItTouchesInOneStep() async throws {
        let (store, interaction, source) = await ready()
        defer { withExtendedLifetime(source) {} }
        store.tool = .rectangle
        drag(interaction, from: CGPoint(x: 0, y: 0), to: CGPoint(x: 50, y: 50))
        store.tool = .rectangle
        drag(interaction, from: CGPoint(x: 100, y: 0), to: CGPoint(x: 150, y: 50))
        store.tool = .eraser
        drag(interaction, from: CGPoint(x: 0, y: 25), to: CGPoint(x: 150, y: 25))
        #expect(store.elements.isEmpty)
        store.undo()
        #expect(store.elements.count == 2)
    }

    @Test func textIsPlacedEditedAndMeasured() async throws {
        let (store, interaction, source) = await ready()
        defer { withExtendedLifetime(source) {} }
        store.tool = .text
        interaction.mouseDown(at: CGPoint(x: 40, y: 40), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 40, y: 40), modifiers: [])
        let id = try #require(store.editingTextID)
        let before = try #require(store.document.element(id: id)).width
        interaction.updateLiveText("Nicholas")
        let whileTyping = try #require(store.document.element(id: id))
        #expect(whileTyping.text == "Nicholas")
        #expect(whileTyping.width > before)
        #expect(store.editingTextID == id)
        interaction.commitText("Hello\nworld")
        let text = try #require(store.document.element(id: id))
        #expect(text.text == "Hello\nworld")
        #expect(text.height == 50)
        #expect(store.editingTextID == nil)
        store.tool = .text
        interaction.mouseDown(at: CGPoint(x: 400, y: 400), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 400, y: 400), modifiers: [])
        interaction.commitText("   ")
        #expect(store.elements.count == 1)
    }

    @Test func textDraggedIntoABigRectangleHugsTheLetters() async throws {
        let (store, interaction, source) = await ready()
        defer { withExtendedLifetime(source) {} }
        store.tool = .text
        drag(interaction, from: CGPoint(x: 40, y: 40), to: CGPoint(x: 440, y: 340))
        let id = try #require(store.editingTextID)
        interaction.commitText("Nicholas")
        let text = try #require(store.document.element(id: id))
        let measured = BoardTextLayout.size(of: "Nicholas", fontSize: text.fontSize, family: text.fontFamily, lineHeight: text.lineHeight)
        #expect(text.width == measured.width && text.height == measured.height)
        #expect(text.width < 400 && text.height < 300)
        #expect(text.x == 40 && text.y == 40)
    }

    @Test func resizingTextSnapsTheBoxToTheLetters() async throws {
        let (store, interaction, source) = await ready()
        defer { withExtendedLifetime(source) {} }
        store.tool = .text
        interaction.mouseDown(at: CGPoint(x: 40, y: 40), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 40, y: 40), modifiers: [])
        let id = try #require(store.editingTextID)
        interaction.commitText("Nicholas")
        let before = try #require(store.document.element(id: id))
        let ids = store.ids
        store.edit {
            BoardEditing.resize(id, to: CGRect(x: 40, y: 40, width: 600, height: 400), in: &$0, ids: ids, measureText: BoardTextLayout.size(of:))
        }
        let after = try #require(store.document.element(id: id))
        let measured = BoardTextLayout.size(of: after)
        #expect(after.fontSize > before.fontSize)
        #expect(after.width == measured.width && after.height == measured.height)
    }

    @Test func changingFontSizeRefitsTheBox() async throws {
        let (store, interaction, source) = await ready()
        defer { withExtendedLifetime(source) {} }
        store.tool = .text
        interaction.mouseDown(at: CGPoint(x: 40, y: 40), modifiers: [], clickCount: 1)
        interaction.mouseUp(at: CGPoint(x: 40, y: 40), modifiers: [])
        let id = try #require(store.editingTextID)
        interaction.commitText("Nicholas")
        let selection = store.selection, ids = store.ids
        store.edit { BoardEditing.apply(.fontSize(60), to: selection, in: &$0, ids: ids, measureText: BoardTextLayout.size(of:)) }
        let text = try #require(store.document.element(id: id))
        let measured = BoardTextLayout.size(of: text)
        #expect(text.fontSize == 60)
        #expect(text.width == measured.width && text.height == measured.height)
    }
}
