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

    /// A placement by the app (finished screens, flow cards, a Star area turning into site cards) applied
    /// to every snapshot, so no undo or redo takes it back.
    public mutating func applyEverywhere(_ delta: BoardDelta) {
        guard !delta.isEmpty else { return }
        for index in undoStack.indices { delta.apply(to: &undoStack[index].elements) }
        for index in redoStack.indices { delta.apply(to: &redoStack[index].elements) }
    }

    public mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}

/// Room a placement made: what sits at or right of `from`, in the rows `top`..`bottom`, moves right.
public struct BoardPush: Equatable, Sendable {
    public var from: Double
    public var top: Double
    public var bottom: Double
    public var distance: Double

    public func covers(_ element: BoardElement) -> Bool {
        let box = BoardGeometry.box(of: element)
        return !element.isDeleted && box.minX >= from && box.maxY > top && box.minY < bottom
    }
}

/// What one change did to the board, field by field, so it can be applied to other copies of the
/// board (undo snapshots) without overwriting what they hold differently.
public struct BoardDelta: Equatable, Sendable {
    public private(set) var added: [BoardElement] = []
    public private(set) var removed: Set<String> = []
    /// Per element id, the keys that changed and their new values (nil: the key was removed).
    public private(set) var changed: [String: [String: BoardValue?]] = [:]
    private var push: BoardPush?
    /// Elements `push` moved. Their new x isn't in `changed`: each copy is moved from where it has them,
    /// so an undo snapshot keeps the person's own sideways move.
    private var pushed: Set<String> = []

    public init(from before: [BoardElement], to after: [BoardElement], push: BoardPush? = nil) {
        self.push = push
        let old = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let afterIDs = Set(after.map(\.id))
        removed = Set(old.keys).subtracting(afterIDs)
        for element in after {
            guard let previous = old[element.id] else {
                added.append(element)
                continue
            }
            guard previous != element else { continue }
            var keys: [String: BoardValue?] = [:]
            for key in Set(previous.raw.keys).union(element.raw.keys) where previous.raw[key] != element.raw[key] {
                keys[key] = .some(element.raw[key])
            }
            if let push, push.covers(previous), element.x == previous.x + push.distance {
                keys["x"] = nil
                pushed.insert(element.id)
            }
            changed[element.id] = keys
        }
    }

    public var isEmpty: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty }

    public func apply(to elements: inout [BoardElement]) {
        if !removed.isEmpty { elements.removeAll { removed.contains($0.id) } }
        for index in elements.indices {
            if let push, pushed.contains(elements[index].id), push.covers(elements[index]) {
                elements[index].x += push.distance
            }
            guard let keys = changed[elements[index].id] else { continue }
            for (key, value) in keys { elements[index][key] = value }
        }
        let present = Set(elements.map(\.id))
        elements.append(contentsOf: added.filter { !present.contains($0.id) })
    }
}
