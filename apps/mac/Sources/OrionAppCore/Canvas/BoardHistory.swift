/// Whole-board snapshots for undo and redo. Elements share storage until edited, so snapshots are cheap.
public struct BoardHistory: Equatable, Sendable {
    public static let limit = 200
    private var undoStack: [[BoardElement]] = []
    private var redoStack: [[BoardElement]] = []

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Call with the board as it was before an edit.
    public mutating func record(_ before: [BoardElement]) {
        undoStack.append(before)
        if undoStack.count > Self.limit { undoStack.removeFirst(undoStack.count - Self.limit) }
        redoStack.removeAll()
    }

    public mutating func undo(current: [BoardElement]) -> [BoardElement]? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    public mutating func redo(current: [BoardElement]) -> [BoardElement]? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
