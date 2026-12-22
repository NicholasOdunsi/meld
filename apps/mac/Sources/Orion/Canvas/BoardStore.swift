import CoreGraphics
import Foundation
import Observation
import OrionAppCore

/// One open board: its document, what's selected, the camera, undo, and saving.
@MainActor
@Observable
final class BoardStore {
    enum Load: Equatable { case loading, ready, failed }

    let roomID: String
    private(set) var load: Load = .loading
    private(set) var document = BoardDocument()
    var camera = BoardCamera()
    var viewSize: CGSize = .zero
    private(set) var selection: Set<String> = []
    /// The screen or flow card under the pointer, including the header row above it. Not saved.
    var hoveredElementID: String?
    var tool: BoardTool = .select
    var style = BoardStyle()
    /// The selection rectangle being dragged, in scene units.
    var marquee: CGRect?
    var editingTextID: String?
    private(set) var notice: String?
    private(set) var history = BoardHistory()
    private(set) var sync = BoardSyncPlan(revision: 0)
    /// True once after a load, so the view can fit the camera to the content.
    private(set) var needsInitialFit = false
    /// A delete that removes a flow card, waiting for the person to confirm it.
    private(set) var pendingDelete: BoardDeleteRequest?

    @ObservationIgnored let ids: BoardIDs
    @ObservationIgnored private weak var source: (any BoardSource)?
    @ObservationIgnored private let clock: () -> Double
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// The save on its way to the server. Only one at a time, and a close or reopen waits for it.
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    /// Boards sent whose answer never came back. One of them may have been written.
    @ObservationIgnored private var unconfirmed: [Data] = []
    @ObservationIgnored private var changeStart: [BoardElement]?
    /// Screens and flows the person deleted, and what the server has been asked. Kept across launches.
    @ObservationIgnored private(set) var items: BoardItemSync {
        didSet { if items != oldValue { persistItems?(items) } }
    }
    @ObservationIgnored private let persistItems: ((BoardItemSync) -> Void)?
    /// Screens and flows on the server's board: the board last saved, or read.
    @ObservationIgnored private var savedItems = BoardDesignItems()
    @ObservationIgnored private var itemSending = false
    @ObservationIgnored private var itemRetry: Task<Void, Never>?
    @ObservationIgnored private var itemAttempt = 0

    init(roomID: String, source: any BoardSource, ids: BoardIDs = .live,
         clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
         items: BoardItemSync = BoardItemSync(), persistItems: ((BoardItemSync) -> Void)? = nil) {
        self.roomID = roomID
        self.source = source
        self.ids = ids
        self.clock = clock
        self.items = items
        self.persistItems = persistItems
    }

    var elements: [BoardElement] { document.elements }
    var canEdit: Bool { load == .ready && !sync.isBlocked }
    var selectedElements: [BoardElement] { document.elements.filter { selection.contains($0.id) } }

    // MARK: Loading

    /// Opening again (the Canvas closed and reopened) first finishes saving what was edited. Reading
    /// the server while that save is still on its way showed the old board, and the save's new revision
    /// was then dropped, so the next edit came back as "changed somewhere else".
    func open() async {
        if load == .ready {
            await flushSave()
            // Still not saved (the site can't be reached): keep this copy and its retries.
            if sync.hasUnsavedChanges && !sync.isBlocked { return }
        }
        await read()
    }

    /// "Reload" after a conflict: the server's copy replaces this one.
    func reload() async {
        if let running = inFlight { await running.value }
        await read()
    }

    private func read() async {
        saveTask?.cancel()
        load = .loading
        switch await source?.readBoard(roomID: roomID) ?? .failed {
        case .ok(let revision, let loaded):
            document = loaded
            unconfirmed = []
            sync.reset(revision: revision)
            history.clear()
            selection = []
            hoveredElementID = nil
            changeStart = nil
            load = .ready
            needsInitialFit = true
            // The server's board replaces this one: whatever it shows is not deleted.
            savedItems = currentItems
            items.onBoard(savedItems)
            kickItems()
        case .failed:
            load = .failed
        }
    }

    func didFit() { needsInitialFit = false }

    // MARK: Editing

    /// One undoable change.
    func edit(_ change: (inout [BoardElement]) -> Void) {
        beginChange()
        applyLive(change)
        endChange()
    }

    /// Starts a change that may be applied many times (a drag) and is undone as one step.
    func beginChange() {
        guard canEdit, changeStart == nil else { return }
        changeStart = document.elements
    }

    func applyLive(_ change: (inout [BoardElement]) -> Void) {
        guard canEdit, changeStart != nil else { return }
        change(&document.elements)
    }

    /// `explicitDelete` when the person deleted things (the eraser): design screens and flows that left the
    /// board then go on the server too. No other change ever removes one there.
    func endChange(explicitDelete: Bool = false) {
        guard let before = changeStart else { return }
        changeStart = nil
        guard before != document.elements else { return }
        let gone = explicitDelete
            ? BoardDesignItems(elements: before).subtracting(currentItems) : BoardDesignItems()
        history.record(before, deleted: gone)
        items.explicitlyDeleted(gone, board: currentItems)
        markEdited()
    }

    /// The person deletes these elements. Removing a flow card takes its screens with it and a reopen
    /// clears undo, so that waits for `confirmPendingDelete()`.
    func requestDelete(_ elementIDs: Set<String>) {
        guard canEdit, changeStart == nil, !elementIDs.isEmpty else { return }
        let flows = BoardDesignItems(elements: document.elements.filter { elementIDs.contains($0.id) }).flowIDs
        if !flows.isEmpty {
            pendingDelete = BoardDeleteRequest(elementIDs: elementIDs, flowIDs: flows)
            return
        }
        delete(elementIDs)
    }

    func confirmPendingDelete() {
        guard let request = pendingDelete else { return }
        pendingDelete = nil
        delete(request.elementIDs)
        selection.subtract(request.elementIDs)
    }

    func cancelPendingDelete() { pendingDelete = nil }

    private func delete(_ elementIDs: Set<String>) {
        let makers = ids
        beginChange()
        applyLive { BoardEditing.delete(elementIDs, in: &$0, ids: makers) }
        endChange(explicitDelete: true)
    }

    /// Frames the app adds itself (finished screens, flow cards). Not an undo step, and every undo
    /// snapshot gets them, so no undo takes them away. Skipped if the board would be too big to save.
    func place(_ change: (inout [BoardElement]) -> Void) {
        guard canEdit else { return }
        var next = document
        change(&next.elements)
        guard next.elements != document.elements else { return }
        guard (try? next.encoded()) != nil else {
            say("This Canvas is full. Remove something first.")
            return
        }
        let present = Set(document.elements.map(\.id))
        let added = next.elements.filter { !present.contains($0.id) }
        history.insertEverywhere(added)
        if var start = changeStart {
            let known = Set(start.map(\.id))
            start.append(contentsOf: added.filter { !known.contains($0.id) })
            changeStart = start
        }
        document = next
        sync.edited(at: clock())
        scheduleSave()
    }

    func cancelChange() {
        if let before = changeStart { document.elements = before }
        changeStart = nil
    }

    /// Never removes anything on the server; brings back what an undone delete removed.
    func undo() {
        guard canEdit, changeStart == nil, let step = history.undoStep(current: document.elements) else { return }
        document.elements = step.elements
        dropMissingSelection()
        items.onBoard(currentItems)
        markEdited()
    }

    /// Redoing an explicit delete deletes again; nothing else does.
    func redo() {
        guard canEdit, changeStart == nil, let step = history.redoStep(current: document.elements) else { return }
        document.elements = step.elements
        dropMissingSelection()
        items.explicitlyDeleted(step.deleted, board: currentItems)
        items.onBoard(currentItems)
        markEdited()
    }

    func select(_ ids: Set<String>) { selection = ids }

    func say(_ text: String) {
        notice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.notice == text else { return }
            self.notice = nil
        }
    }

    // MARK: Camera

    func fitAll() {
        guard viewSize.width > 0, let bounds = BoardGeometry.bounds(of: document.elements) else { return }
        camera = BoardCamera.fitting(bounds, in: viewSize)
    }

    func zoom(to value: Double) {
        camera.setZoom(value, keeping: CGPoint(x: viewSize.width / 2, y: viewSize.height / 2))
    }

    // MARK: Saving

    /// Saves now, waiting for a save already on its way and then saving what was edited meanwhile.
    /// A save in flight used to make this return at once, so closing the Canvas mid-save lost the rest.
    func flushSave() async {
        saveTask?.cancel()
        var attempts = 0
        // Bounded: a board too big to save keeps coming back dirty.
        while attempts < 5 {
            if let running = inFlight {
                await running.value
                continue
            }
            let due: Bool = switch sync.phase {
            case .dirty: true
            case .retrying: attempts == 0
            default: false
            }
            guard due, let work = startSave(force: true) else { break }
            attempts += 1
            await work.value
        }
        await sendItems()
    }

    func isDismissed(_ element: BoardElement) -> Bool { items.isDismissed(element) }
    func isDismissed(flowID: String) -> Bool { items.isDismissed(flowID: flowID) }

    private var currentItems: BoardDesignItems { BoardDesignItems(elements: document.elements) }

    func retrySave() {
        sync.retry(at: clock())
        scheduleSave()
    }

    private func markEdited() {
        sync.edited(at: clock())
        scheduleSave()
        kickItems()
    }

    private func dropMissingSelection() {
        let present = Set(document.elements.map(\.id))
        selection = selection.intersection(present)
        if let editing = editingTextID, !present.contains(editing) { editingTextID = nil }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        guard let due = sync.nextSaveTime() else { return }
        let delay = max(0, due - clock())
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.startSave(force: false)?.value
        }
    }

    /// Starts a save unless one is already on its way (its end schedules the next one).
    private func startSave(force: Bool) -> Task<Void, Never>? {
        guard inFlight == nil, let due = sync.nextSaveTime(), force || clock() >= due else { return nil }
        let work = Task { [weak self] () -> Void in await self?.save() }
        inFlight = work
        return work
    }

    private func save() async {
        defer { inFlight = nil }
        let data: Data
        do {
            data = try document.encoded()
        } catch {
            // Too big (or otherwise unsavable): take the last edit back and tell the person.
            // Not a delete: whatever this takes off the board stays on the server.
            if let step = history.undoStep(current: document.elements) {
                document.elements = step.elements
                dropMissingSelection()
                items.onBoard(currentItems)
            }
            say("This Canvas is full. Remove something first.")
            sync.edited(at: clock())
            scheduleSave()
            return
        }
        guard let expected = sync.beginSave(at: clock(), force: true) else { return }
        let sentItems = currentItems
        var result = await source?.saveBoard(roomID: roomID, expectedRevision: expected, document: data) ?? .failed
        var resend = false
        var nowSaved: BoardDesignItems?
        switch result {
        case .saved:
            unconfirmed = []
            nowSaved = sentItems
        case .failed: unconfirmed = Array((unconfirmed + [data]).suffix(4))
        case .conflict:
            // A save whose answer was lost (or that went again through the page after a timeout) may
            // have been written. Then the server holds this app's own board, not someone else's.
            if case .ok(let revision, let server)? = await source?.readBoard(roomID: roomID),
               let written = try? server.encoded(), written == data || unconfirmed.contains(written) {
                resend = written != data
                result = .saved(revision: revision)
                unconfirmed = []
                nowSaved = BoardDesignItems(elements: server.elements)
            }
        }
        sync.finish(result, at: clock())
        if resend { sync.edited(at: clock()) }
        scheduleSave()
        // Deletes go out only for a board the server has taken. A refused or failed save sends none.
        if let nowSaved {
            savedItems = nowSaved
            await sendItems()
        }
    }

    private func kickItems() {
        guard !itemSending else { return }
        Task { [weak self] in await self?.sendItems() }
    }

    /// One request at a time, each worked out from the board as it is now.
    private func sendItems() async {
        guard !itemSending, let source else { return }
        itemRetry?.cancel()
        itemRetry = nil
        itemSending = true
        defer { itemSending = false }
        while let batch = items.next(board: currentItems, saved: savedItems) {
            items.sending(batch)
            let ok = await source.setItemsDeleted(
                roomID: roomID, screenIDs: batch.items.screenIDs.sorted(), flowIDs: batch.items.flowIDs.sorted(),
                deleted: batch.deleted)
            items.finished(batch, ok: ok)
            guard ok else {
                scheduleItemRetry()
                return
            }
            itemAttempt = 0
        }
    }

    private func scheduleItemRetry() {
        guard itemAttempt < Self.itemRetryDelays.count else { return } // the next edit, save or open tries again
        let delay = Self.itemRetryDelays[itemAttempt]
        itemAttempt += 1
        itemRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.sendItems()
        }
    }

    private static let itemRetryDelays: [Double] = [2, 5, 15, 60]
}

/// A delete that removes flow cards (and with them their screens), waiting for a yes.
struct BoardDeleteRequest: Equatable {
    let elementIDs: Set<String>
    let flowIDs: Set<String>
}
