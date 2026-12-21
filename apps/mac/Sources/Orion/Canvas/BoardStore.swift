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

    @ObservationIgnored let ids: BoardIDs
    @ObservationIgnored private weak var source: (any BoardSource)?
    @ObservationIgnored private let clock: () -> Double
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// The save on its way to the server. Only one at a time, and a close or reopen waits for it.
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    /// Boards sent whose answer never came back. One of them may have been written.
    @ObservationIgnored private var unconfirmed: [Data] = []
    @ObservationIgnored private var changeStart: [BoardElement]?
    /// Design screens and flows on the board after the last change, and the removals to tell the server.
    @ObservationIgnored private var designItems = BoardDesignItems()
    @ObservationIgnored private(set) var itemChanges = BoardItemChanges()
    @ObservationIgnored private var itemRetry: Task<Void, Never>?

    init(roomID: String, source: any BoardSource, ids: BoardIDs = .live,
         clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.roomID = roomID
        self.source = source
        self.ids = ids
        self.clock = clock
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
            designItems = BoardDesignItems(elements: loaded.elements)
            unconfirmed = []
            sync.reset(revision: revision)
            history.clear()
            selection = []
            hoveredElementID = nil
            changeStart = nil
            load = .ready
            needsInitialFit = true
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

    func endChange() {
        guard let before = changeStart else { return }
        changeStart = nil
        guard before != document.elements else { return }
        history.record(before)
        markEdited()
    }

    func cancelChange() {
        if let before = changeStart { document.elements = before }
        changeStart = nil
    }

    func undo() {
        guard canEdit, changeStart == nil, let previous = history.undo(current: document.elements) else { return }
        document.elements = previous
        dropMissingSelection()
        markEdited()
    }

    func redo() {
        guard canEdit, changeStart == nil, let next = history.redo(current: document.elements) else { return }
        document.elements = next
        dropMissingSelection()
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
        // A save that went through already sent them; one that failed leaves them for its retry.
        if attempts == 0 { await sendItemChanges() }
    }

    func isDismissed(_ element: BoardElement) -> Bool { itemChanges.isDismissed(element) }
    func isDismissed(flowID: String) -> Bool { itemChanges.isDismissed(flowID: flowID) }

    func retrySave() {
        sync.retry(at: clock())
        scheduleSave()
    }

    private func markEdited() {
        recordItems()
        sync.edited(at: clock())
        scheduleSave()
    }

    private func recordItems() {
        let now = BoardDesignItems(elements: document.elements)
        itemChanges.record(from: designItems, to: now)
        designItems = now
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
            if let previous = history.undo(current: document.elements) {
                document.elements = previous
                dropMissingSelection()
                recordItems()
            }
            say("This Canvas is full. Remove something first.")
            sync.edited(at: clock())
            scheduleSave()
            return
        }
        guard let expected = sync.beginSave(at: clock(), force: true) else { return }
        var result = await source?.saveBoard(roomID: roomID, expectedRevision: expected, document: data) ?? .failed
        var resend = false
        switch result {
        case .saved: unconfirmed = []
        case .failed: unconfirmed = Array((unconfirmed + [data]).suffix(4))
        case .conflict:
            // A save whose answer was lost (or that went again through the page after a timeout) may
            // have been written. Then the server holds this app's own board, not someone else's.
            if case .ok(let revision, let server)? = await source?.readBoard(roomID: roomID),
               let written = try? server.encoded(), written == data || unconfirmed.contains(written) {
                resend = written != data
                result = .saved(revision: revision)
                unconfirmed = []
            }
        }
        sync.finish(result, at: clock())
        if resend { sync.edited(at: clock()) }
        scheduleSave()
        if case .saved = result { await sendItemChanges() }
    }

    /// Tells the server which screens and flows left the board (or came back with undo). Sent after
    /// the board itself is saved; a refused batch is tried again shortly and on the next save.
    private func sendItemChanges(attempt: Int = 0) async {
        guard itemChanges.hasPending, let source else { return }
        itemRetry?.cancel()
        var failed = false
        for batch in itemChanges.take() {
            let ok = await source.setItemsDeleted(
                roomID: roomID, screenIDs: batch.screenIDs.sorted(), flowIDs: batch.flowIDs.sorted(), deleted: batch.deleted)
            if !ok {
                itemChanges.failed(batch)
                failed = true
            }
        }
        guard failed, attempt < Self.itemRetryDelays.count else { return }
        let delay = Self.itemRetryDelays[attempt]
        itemRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.sendItemChanges(attempt: attempt + 1)
        }
    }

    private static let itemRetryDelays: [Double] = [2, 5, 15]
}
