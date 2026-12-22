/// Whole-board snapshots for undo and redo. Elements share storage until edited, so snapshots are cheap.
///
/// Each step also remembers the design screens and flows the person explicitly deleted in it, so undo can
/// bring them back on the server and redo can delete them again. Nothing else counts as a removal.
public struct BoardHistory: Equatable, Sendable {
    public static let limit = 200

    private struct Step: Equatable, Sendable {
        var elements: [BoardElement]
        var deleted: BoardDesignItems
    }

    private var undoStack: [Step] = []
    private var redoStack: [Step] = []

    public init() {}

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Call with the board as it was before an edit, and what that edit explicitly deleted.
    public mutating func record(_ before: [BoardElement], deleted: BoardDesignItems = BoardDesignItems()) {
        undoStack.append(Step(elements: before, deleted: deleted))
        if undoStack.count > Self.limit { undoStack.removeFirst(undoStack.count - Self.limit) }
        redoStack.removeAll()
    }

    public mutating func undo(current: [BoardElement]) -> [BoardElement]? { undoStep(current: current)?.elements }
    public mutating func redo(current: [BoardElement]) -> [BoardElement]? { redoStep(current: current)?.elements }

    /// The board before the last step, and what that step had explicitly deleted (now back).
    public mutating func undoStep(current: [BoardElement]) -> (elements: [BoardElement], restored: BoardDesignItems)? {
        guard let step = undoStack.popLast() else { return nil }
        redoStack.append(Step(elements: current, deleted: step.deleted))
        return (step.elements, step.deleted)
    }

    /// The board after the next step, and what that step explicitly deletes again.
    public mutating func redoStep(current: [BoardElement]) -> (elements: [BoardElement], deleted: BoardDesignItems)? {
        guard let step = redoStack.popLast() else { return nil }
        undoStack.append(Step(elements: current, deleted: step.deleted))
        return (step.elements, step.deleted)
    }

    /// Frames placed by the app, not the person: every snapshot gets them, so no undo or redo takes them away.
    public mutating func insertEverywhere(_ elements: [BoardElement]) {
        guard !elements.isEmpty else { return }
        func add(_ step: inout Step) {
            let present = Set(step.elements.map(\.id))
            step.elements.append(contentsOf: elements.filter { !present.contains($0.id) })
        }
        for index in undoStack.indices { add(&undoStack[index]) }
        for index in redoStack.indices { add(&redoStack[index]) }
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
