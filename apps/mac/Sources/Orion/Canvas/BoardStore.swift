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
    /// Flows undo brought back that the server's list hasn't shown since. Not kept between launches.
    @ObservationIgnored private var unlistedRestores: Set<String> = []
    /// Screens and flows the person deleted, and what the server has been asked. Kept across launches.
    @ObservationIgnored private(set) var items: BoardItemSync {
        didSet { if items != oldValue { itemStorage?.save(items) } }
    }
    /// Where `items` is kept between launches (per site, account and chat). Read on the first board
    /// read that knows the account.
    @ObservationIgnored private let itemStorage: BoardItemStorage?
    @ObservationIgnored private var itemsLoaded = false
    @ObservationIgnored private let itemRetryDelays: [Double]
    /// Screens and flows on the server's board: the board last saved, or read.
    @ObservationIgnored private var savedItems = BoardDesignItems()
    @ObservationIgnored private var itemSending = false
    /// What the boards sent since the current item request started show.
    @ObservationIgnored private var shownSinceRequest = BoardDesignItems()
    /// A save, read or timed retry asked for deletes while the request now running was only restoring.
    @ObservationIgnored private var itemDeletesDue = false
    @ObservationIgnored private var itemRetry: Task<Void, Never>?
    @ObservationIgnored private var itemAttempt = 0

    init(roomID: String, source: any BoardSource, ids: BoardIDs = .live,
         clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
         items: BoardItemSync = BoardItemSync(), itemStorage: BoardItemStorage? = nil,
         itemRetryDelays: [Double] = [2, 5, 15, 60]) {
        self.roomID = roomID
        self.source = source
        self.ids = ids
        self.clock = clock
        self.items = items
        self.itemStorage = itemStorage
        self.itemRetryDelays = itemRetryDelays
    }

    var elements: [BoardElement] { document.elements }
    var canEdit: Bool { load == .ready && !sync.isBlocked }
    var selectedElements: [BoardElement] { document.elements.filter { selection.contains($0.id) } }

    // MARK: Loading

    /// Opening again (the Canvas closed and reopened) first finishes saving what was edited. Reading
    /// the server while that save is still on its way showed the old board, and the save's new revision
    /// was then dropped, so the next edit came back as "changed somewhere else".
    func open() async {
        pendingDelete = nil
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
            unlistedRestores = []
            selection = []
            hoveredElementID = nil
            changeStart = nil
            load = .ready
            needsInitialFit = true
            if !itemsLoaded, let storage = itemStorage, let stored = storage.load() {
                items = stored
                itemsLoaded = true
            }
            // The server's board replaces this one: whatever it shows is not deleted.
            savedItems = currentItems
            items.onBoard(savedItems)
            await sendOwedItems() // the board is ready; this only finishes what the server owes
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
    func endChange(explicitDelete: Bool = false, flowScreens: [String: Set<String>] = [:]) {
        guard let before = changeStart else { return }
        changeStart = nil
        guard before != document.elements else { return }
        let gone = explicitDelete
            ? BoardDesignItems(elements: before).subtracting(currentItems) : BoardDesignItems()
        history.record(before, deleted: gone)
        items.explicitlyDeleted(gone, board: currentItems, flowScreens: flowScreens)
        markEdited()
    }

    /// The person deletes these elements. Removing a flow card takes its screens with it and a reopen
    /// clears undo, so that waits for `confirmPendingDelete()`.
    func requestDelete(_ elementIDs: Set<String>) {
        guard canEdit, changeStart == nil, !elementIDs.isEmpty else { return }
        // What actually leaves the board: a card with another copy left takes nothing with it.
        var after = document.elements
        BoardEditing.delete(elementIDs, in: &after, ids: ids)
        let leaving = currentItems.subtracting(BoardDesignItems(elements: after))
        if !leaving.flowIDs.isEmpty {
            pendingDelete = BoardDeleteRequest(elementIDs: elementIDs, flowIDs: leaving.flowIDs, screenIDs: leaving.screenIDs)
            return
        }
        delete(elementIDs)
    }

    /// `flowScreens`: per flow, the screens it takes with it, kept hidden while the flow is deleted.
    func confirmPendingDelete(flowScreens: [String: Set<String>] = [:]) {
        guard let request = pendingDelete else { return }
        pendingDelete = nil
        // A taken screen can also have a frame of its own, which would be left showing a deleted screen.
        let taken = flowScreens.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let leaving = request.elementIDs.union(elements.filter {
            !BoardDesignItems(elements: [$0]).screenIDs.isDisjoint(with: taken)
        }.map(\.id))
        delete(leaving, flowScreens: flowScreens)
        selection.subtract(leaving)
    }

    func cancelPendingDelete() { pendingDelete = nil }

    /// What deleting took from each flow that undo brought back and the flow list hasn't shown since. Any
    /// other flow is up to the lists: screens move on, and memory would delete ones it no longer owns.
    var restoredFlowScreens: [String: Set<String>] { items.flowScreens.filter { unlistedRestores.contains($0.key) } }

    /// The server's live screens and flows (the stream). Something someone else restored stops being hidden.
    func noteServerLive(_ live: BoardDesignItems) {
        items.serverLive(live)
        // A flow listed while its restore is still owed may be from before the delete.
        unlistedRestores.subtract(live.flowIDs.subtracting(items.attempted.flowIDs))
    }

    private func delete(_ elementIDs: Set<String>, flowScreens: [String: Set<String>] = [:]) {
        let makers = ids
        beginChange()
        applyLive { BoardEditing.delete(elementIDs, in: &$0, ids: makers) }
        endChange(explicitDelete: true, flowScreens: flowScreens)
    }

    /// Frames the app adds itself (finished screens, flow cards). Not an undo step, and every undo
    /// snapshot gets them, so no undo takes them away. Skipped if the board would be too big to save.
    func place(push: BoardPush? = nil, _ change: (inout [BoardElement]) -> Void) {
        guard canEdit else { return }
        var next = document
        change(&next.elements)
        guard next.elements != document.elements else { return }
        guard (try? next.encoded()) != nil else {
            say("This Canvas is full. Remove something first.")
            return
        }
        // The whole placement (new cards, a Star area hidden, things moved right) goes into every
        // snapshot, so undo never brings back what it replaced.
        let delta = BoardDelta(from: document.elements, to: next.elements, push: push)
        history.applyEverywhere(delta)
        if var start = changeStart {
            delta.apply(to: &start)
            changeStart = start
        }
        document = next
        sync.edited(at: clock())
        scheduleSave()
    }

    /// Frames for finished designs the board lacks, leaving off what the person deleted.
    func missingFrames(screens: [StreamScreen], flows: [StreamFlow]) -> [BoardElement] {
        // Screens and flows are listed separately, so after undo a flow's screens can show up before
        // the flow does. Its card is already back: they get no frames of their own meanwhile.
        let unlisted = currentItems.flowIDs.subtracting(flows.map { $0.id.lowercased() })
        return BoardScreenFrames.missing(screens: screens, elements: elements, ids: ids, flows: flows)
            // A screen or flow removed from this board stays removed, even before the stream drops it.
            .filter { !isDismissed($0) && !items.wasTaken($0, byAnyOf: unlisted) }
    }

    /// A Star's site flow cards, in place of its area. Things in the way move right.
    func placeSiteFlows(starID: String, flowIDs: [String]) {
        guard let next = SiteFlowPlacement.placement(starID: starID, flowIDs: flowIDs, elements: elements, ids: ids)
        else { return }
        place(push: next.push) { $0 = next.elements }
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
        unlistedRestores.formUnion(step.restored.flowIDs)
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
        await sendItems(deletes: false)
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
        kickItems(deletes: false) // restores only; deletes wait for the save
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
        let work = Task { [weak self] () -> Void in
            // The delete request comes after the save is over, so a slow one never holds up the next save.
            if await self?.save() == true { await self?.sendOwedItems() }
        }
        inFlight = work
        return work
    }

    /// True when the server took a board, so what it owes can be sent.
    private func save() async -> Bool {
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
            return false
        }
        guard let expected = sync.beginSave(at: clock(), force: true) else { return false }
        let sentItems = currentItems
        shownSinceRequest = shownSinceRequest.union(sentItems)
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
        guard let nowSaved else { return false }
        savedItems = nowSaved
        return true
    }

    private func kickItems(deletes: Bool) {
        guard !itemSending else { return }
        Task { [weak self] in await self?.sendItems(deletes: deletes) }
    }

    /// Right after a save or read: the site is reachable, so retries start over.
    private func sendOwedItems() async {
        itemRetry?.cancel()
        itemRetry = nil
        itemAttempt = 0
        await sendItems(deletes: true)
    }

    /// One request at a time, each worked out from the board as it is now.
    /// `deletes` only after a save or read, and from the retries of one. A request already running picks
    /// them up. Either way they go only while the board is loaded with nothing left to save: otherwise
    /// `savedItems` may not be what the server holds, and the server skips what its board shows yet still
    /// answers "ok". The next save or read asks again. A pending retry is left alone, since this call may
    /// not send what it is waiting to send.
    private func sendItems(deletes: Bool) async {
        if deletes { itemDeletesDue = true }
        guard !itemSending, let source else { return }
        itemSending = true
        defer {
            itemSending = false
            itemDeletesDue = false
        }
        while let batch = items.next(board: currentItems, saved: savedItems,
                                     deletes: itemDeletesDue && load == .ready && sync.phase == .clean) {
            items.sending(batch)
            shownSinceRequest = BoardDesignItems()
            let ok = await source.setItemsDeleted(
                roomID: roomID, screenIDs: batch.items.screenIDs.sorted(), flowIDs: batch.items.flowIDs.sorted(),
                deleted: batch.deleted)
            // The server skips a delete for what its board shows, and still says "ok". A board sent meanwhile
            // may have shown some of these, so those aren't done and go again.
            var done = batch
            if batch.deleted { done.items = batch.items.subtracting(shownSinceRequest) }
            items.finished(done, ok: ok)
            guard ok else {
                scheduleItemRetry()
                return
            }
            itemAttempt = 0
        }
    }

    private func scheduleItemRetry() {
        // One at a time. Once they run out, the next save or open starts over.
        guard itemRetry == nil, itemAttempt < itemRetryDelays.count else { return }
        let delay = itemRetryDelays[itemAttempt]
        itemAttempt += 1
        itemRetry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            itemRetry = nil
            // Sends what the last saved board dropped; the server skips anything its board still shows.
            await sendItems(deletes: true)
        }
    }

}

/// A delete that removes flow cards (and with them their screens), waiting for a yes.
struct BoardDeleteRequest: Equatable {
    let elementIDs: Set<String>
    let flowIDs: Set<String>
    /// Design screens whose frames go in the same delete.
    var screenIDs: Set<String> = []
}

/// Keeps a board's `BoardItemSync` between launches.
@MainActor
protocol BoardItemStorage: AnyObject {
    /// Nil until the account is known.
    func load() -> BoardItemSync?
    func save(_ items: BoardItemSync)
}
