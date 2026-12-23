import Foundation

/// The design screens and flows the board shows, by their server ids (lowercased uuids).
public struct BoardDesignItems: Codable, Equatable, Sendable {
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

    public var isEmpty: Bool { screenIDs.isEmpty && flowIDs.isEmpty }
    public func union(_ other: Self) -> Self {
        Self(screenIDs: screenIDs.union(other.screenIDs), flowIDs: flowIDs.union(other.flowIDs))
    }
    public func subtracting(_ other: Self) -> Self {
        Self(screenIDs: screenIDs.subtracting(other.screenIDs), flowIDs: flowIDs.subtracting(other.flowIDs))
    }
    public func intersection(_ other: Self) -> Self {
        Self(screenIDs: screenIDs.intersection(other.screenIDs), flowIDs: flowIDs.intersection(other.flowIDs))
    }
}

/// One call to the server: remove (or restore) these screens and flows.
public struct BoardItemBatch: Equatable, Sendable {
    public var items: BoardDesignItems
    public var deleted: Bool

    public init(items: BoardDesignItems, deleted: Bool) {
        self.items = items
        self.deleted = deleted
    }

    public init(screenIDs: Set<String> = [], flowIDs: Set<String> = [], deleted: Bool) {
        self.init(items: BoardDesignItems(screenIDs: screenIDs, flowIDs: flowIDs), deleted: deleted)
    }
}

/// Which design screens and flows the server should remove or bring back for this board.
///
/// The rule: only an explicit delete by the person removes a screen or flow on the server. Undo, a
/// rolled-back edit or the server's board replacing this one never does. A delete is sent only once the
/// board without that frame has been saved; once a delete has been tried (even if its answer was lost),
/// the screen comes back whenever its frame is on the board again.
public struct BoardItemSync: Codable, Equatable, Sendable {
    /// Explicitly deleted and not brought back. Placement leaves these off the board.
    public private(set) var deleted = BoardDesignItems()
    /// A delete was sent for these and may have landed. Cleared by a confirmed restore.
    public private(set) var attempted = BoardDesignItems()
    /// The server confirmed these deletes.
    public private(set) var confirmed = BoardDesignItems()
    /// The screens a deleted flow took with it, by flow. Hidden while their flow is deleted, so they
    /// can't come back as loose frames before the server's lists catch up.
    public private(set) var flowScreens: [String: Set<String>] = [:]
    /// Confirmed deletes the server's live list has since dropped. If one shows up live again,
    /// someone restored it, and it stops being hidden.
    public private(set) var seenGone = BoardDesignItems()

    public static let maxBatch = 200

    public init() {}

    public func isDismissed(screenID: String) -> Bool {
        let id = screenID.lowercased()
        return deleted.screenIDs.contains(id)
            || deleted.flowIDs.contains { flowScreens[$0]?.contains(id) == true }
    }
    public func isDismissed(flowID: String) -> Bool { deleted.flowIDs.contains(flowID.lowercased()) }

    /// Whether `element` shows a screen that deleting one of these flows took with it.
    public func wasTaken(_ element: BoardElement, byAnyOf flowIDs: Set<String>) -> Bool {
        guard let id = BoardDesignItems.designScreenID(boardScreenID: BoardFactory.screenID(fromLink: element.link))
        else { return false }
        return flowIDs.contains { flowScreens[$0]?.contains(id) == true }
    }

    /// Whether placing `element` would bring back something the person deleted.
    public func isDismissed(_ element: BoardElement) -> Bool {
        if let id = BoardDesignItems.designScreenID(boardScreenID: BoardFactory.screenID(fromLink: element.link)) {
            return isDismissed(screenID: id)
        }
        if let flow = BoardFactory.flowID(fromLink: element.link) { return isDismissed(flowID: flow) }
        return false
    }

    /// The person deleted these (or redid that delete). Only items no longer on the board count, so
    /// deleting one of two copies of a screen removes nothing.
    public mutating func explicitlyDeleted(_ items: BoardDesignItems, board: BoardDesignItems,
                                           flowScreens taken: [String: Set<String>] = [:]) {
        let gone = items.subtracting(board)
        deleted = deleted.union(gone)
        for (flow, screens) in taken where gone.flowIDs.contains(flow.lowercased()) {
            flowScreens[flow.lowercased()] = Set(screens.map { $0.lowercased() })
        }
    }

    /// The server's live screens and flows. A confirmed delete that went missing and then came back
    /// was restored by someone else: stop hiding it, even before it has a frame again.
    public mutating func serverLive(_ live: BoardDesignItems) {
        let gone = confirmed.subtracting(live)
        seenGone = seenGone.union(gone)
        let back = seenGone.intersection(live)
        guard !back.isEmpty else { return }
        deleted = deleted.subtracting(back)
        attempted = attempted.subtracting(back)
        confirmed = confirmed.subtracting(back)
        seenGone = seenGone.subtracting(back)
    }

    /// Anything on the board again (undo, or the server's copy shows it) is no longer deleted.
    public mutating func onBoard(_ board: BoardDesignItems) {
        deleted = deleted.subtracting(board)
    }

    /// The next request, given the board now and the board last saved (or read) on the server.
    /// Restores come first: a frame on the board must not point at a deleted screen.
    /// `deletes` only after a board was saved or read, and from that request's timed retries: an old pending
    /// delete must not go out on a later edit, when another Mac may be showing the screen again. At most
    /// `maxBatch` of each kind.
    public func next(board: BoardDesignItems, saved: BoardDesignItems, deletes: Bool = true) -> BoardItemBatch? {
        let restore = attempted.intersection(board)
        if !restore.isEmpty { return BoardItemBatch(items: Self.chunk(restore), deleted: false) }
        guard deletes else { return nil }
        let remove = deleted.subtracting(board).subtracting(saved).subtracting(confirmed)
        if !remove.isEmpty { return BoardItemBatch(items: Self.chunk(remove), deleted: true) }
        return nil
    }

    private static func chunk(_ items: BoardDesignItems) -> BoardDesignItems {
        BoardDesignItems(screenIDs: Set(items.screenIDs.sorted().prefix(maxBatch)),
                         flowIDs: Set(items.flowIDs.sorted().prefix(maxBatch)))
    }

    /// Call before sending: from now on the delete may have landed.
    public mutating func sending(_ batch: BoardItemBatch) {
        if batch.deleted { attempted = attempted.union(batch.items) }
    }

    public mutating func finished(_ batch: BoardItemBatch, ok: Bool) {
        guard ok else { return }
        if batch.deleted {
            confirmed = confirmed.union(batch.items)
        } else {
            attempted = attempted.subtracting(batch.items)
            confirmed = confirmed.subtracting(batch.items)
            seenGone = seenGone.subtracting(batch.items)
        }
    }
}
