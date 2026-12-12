import Testing
@testable import OrionAppCore

struct BoardHistoryTests {
    private func board(_ ids: String...) -> [BoardElement] { ids.map { BoardElement(id: $0, type: "rectangle", fields: [:]) } }

    @Test func undoAndRedo() {
        var history = BoardHistory()
        #expect(!history.canUndo)
        history.record(board("a"))
        #expect(history.undo(current: board("a", "b")) == board("a"))
        #expect(history.canRedo)
        #expect(history.redo(current: board("a")) == board("a", "b"))
        #expect(history.undo(current: board("a", "b")) == board("a"))
        #expect(history.undo(current: board("a")) == nil)
    }

    @Test func recordingClearsRedoAndCaps() {
        var history = BoardHistory()
        history.record(board("a"))
        _ = history.undo(current: board("b"))
        history.record(board("c"))
        #expect(!history.canRedo)
        for index in 0..<250 { history.record(board("x\(index)")) }
        var count = 0
        var current = board()
        while let previous = history.undo(current: current) { current = previous; count += 1 }
        #expect(count == BoardHistory.limit)
    }
}
