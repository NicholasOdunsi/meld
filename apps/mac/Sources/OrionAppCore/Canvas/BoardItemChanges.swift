import Foundation

/// The design screens and flows the board shows, by their server ids (lowercased uuids).
public struct BoardDesignItems: Equatable, Sendable {
    public var screenIDs: Set<String> = []
    public var flowIDs: Set<String> = []

    public init(screenIDs: Set<String> = [], flowIDs: Set<String> = []) {
        self.screenIDs = screenIDs
        self.flowIDs = flowIDs
    }

    public init(elements: [BoardElement]) {
        for element in elements where !element.isDeleted && element.kind == .embeddable {
            if let id = Self.designScreenID(boardScreenID: BoardFactory.screenID(fromLink: element.link)) {
                screenIDs.insert(id)
            }
            if let flow = BoardFactory.flowID(fromLink: element.link) { flowIDs.insert(flow) }
        }
    }

    /// `ds-<uuid>` is a built design screen. Pasted and drawn screens have no server row.
    public static func designScreenID(boardScreenID: String?) -> String? {
        guard let boardScreenID, boardScreenID.hasPrefix("ds-"),
              let uuid = UUID(uuidString: String(boardScreenID.dropFirst(3))) else { return nil }
        return uuid.uuidString.lowercased()
    }
}

/// One call to the server: remove (or, for undo, restore) these screens and flows.
public struct BoardItemBatch: Equatable, Sendable {
    public var screenIDs: Set<String>
    public var flowIDs: Set<String>
    public var deleted: Bool

    public init(screenIDs: Set<String>, flowIDs: Set<String>, deleted: Bool) {
        self.screenIDs = screenIDs
        self.flowIDs = flowIDs
        self.deleted = deleted
    }

    public var isEmpty: Bool { screenIDs.isEmpty && flowIDs.isEmpty }
}

/// Screens and flows removed from the board, and put back by undo, that the server has not heard about yet.
///
/// The Mac places every built screen and flow that has no frame on the board. A frame removed only from
/// the board therefore came back on the next open, so a removal also removes the screen or flow itself.
/// `dismissed` is what this app removed and has not put back; placement skips it until the server's own
/// list catches up.
public struct BoardItemChanges: Equatable, Sendable {
    public private(set) var dismissed = BoardDesignItems()
    private var removing = BoardDesignItems()
    private var restoring = BoardDesignItems()

    public init() {}

    public var hasPending: Bool { !(removing.screenIDs.isEmpty && removing.flowIDs.isEmpty
        && restoring.screenIDs.isEmpty && restoring.flowIDs.isEmpty) }

    public func isDismissed(screenID: String) -> Bool { dismissed.screenIDs.contains(screenID.lowercased()) }
    public func isDismissed(flowID: String) -> Bool { dismissed.flowIDs.contains(flowID.lowercased()) }

    /// Whether placing `element` would bring back something the person removed.
    public func isDismissed(_ element: BoardElement) -> Bool {
        if let id = BoardDesignItems.designScreenID(boardScreenID: BoardFactory.screenID(fromLink: element.link)) {
            return isDismissed(screenID: id)
        }
        if let flow = BoardFactory.flowID(fromLink: element.link) { return isDismissed(flowID: flow) }
        return false
    }

    /// Records one change of the board. Only things that were on it and left, or came back, count;
    /// a newly placed screen is neither.
    public mutating func record(from old: BoardDesignItems, to new: BoardDesignItems) {
        for id in old.screenIDs.subtracting(new.screenIDs) {
            dismissed.screenIDs.insert(id)
            if restoring.screenIDs.remove(id) == nil { removing.screenIDs.insert(id) }
        }
        for id in old.flowIDs.subtracting(new.flowIDs) {
            dismissed.flowIDs.insert(id)
            if restoring.flowIDs.remove(id) == nil { removing.flowIDs.insert(id) }
        }
        for id in new.screenIDs.subtracting(old.screenIDs) where dismissed.screenIDs.contains(id) {
            dismissed.screenIDs.remove(id)
            if removing.screenIDs.remove(id) == nil { restoring.screenIDs.insert(id) }
        }
        for id in new.flowIDs.subtracting(old.flowIDs) where dismissed.flowIDs.contains(id) {
            dismissed.flowIDs.remove(id)
            if removing.flowIDs.remove(id) == nil { restoring.flowIDs.insert(id) }
        }
    }

    /// Hands out what to send and forgets it; `failed` puts a batch back.
    public mutating func take() -> [BoardItemBatch] {
        let batches = [
            BoardItemBatch(screenIDs: removing.screenIDs, flowIDs: removing.flowIDs, deleted: true),
            BoardItemBatch(screenIDs: restoring.screenIDs, flowIDs: restoring.flowIDs, deleted: false),
        ].filter { !$0.isEmpty }
        removing = BoardDesignItems()
        restoring = BoardDesignItems()
        return batches
    }

    /// The server didn't take `batch`. Anything the board changed back meanwhile cancels out.
    public mutating func failed(_ batch: BoardItemBatch) {
        if batch.deleted {
            for id in batch.screenIDs where restoring.screenIDs.remove(id) == nil { removing.screenIDs.insert(id) }
            for id in batch.flowIDs where restoring.flowIDs.remove(id) == nil { removing.flowIDs.insert(id) }
        } else {
            for id in batch.screenIDs where removing.screenIDs.remove(id) == nil { restoring.screenIDs.insert(id) }
            for id in batch.flowIDs where removing.flowIDs.remove(id) == nil { restoring.flowIDs.insert(id) }
        }
    }
}
