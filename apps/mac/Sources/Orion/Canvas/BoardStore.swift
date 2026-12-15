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
    @ObservationIgnored private var changeStart: [BoardElement]?
    @ObservationIgnored private let retryDelays: [Duration]

    /// `retryDelays` are the waits between reads that fail. Right after the Mac wakes, or after a
    /// website update, the page that reads the board can still be loading for a few seconds.
    init(roomID: String, source: any BoardSource, ids: BoardIDs = .live,
         clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
         retryDelays: [Duration] = [.milliseconds(500), .seconds(1), .seconds(2), .seconds(4)]) {
        self.roomID = roomID
        self.source = source
        self.ids = ids
        self.clock = clock
        self.retryDelays = retryDelays
    }

    var elements: [BoardElement] { document.elements }
    var canEdit: Bool { load == .ready && !sync.isBlocked }
    var selectedElements: [BoardElement] { document.elements.filter { selection.contains($0.id) } }

    // MARK: Loading

    func open() async {
        saveTask?.cancel()
        load = .loading
        var waits = retryDelays[...]
        while true {
            if case .ok(let revision, let loaded) = await source?.readBoard(roomID: roomID) ?? .failed {
                document = loaded
                sync.reset(revision: revision)
                history.clear()
                selection = []
                hoveredElementID = nil
                changeStart = nil
                load = .ready
                needsInitialFit = true
                return
            }
            guard let wait = waits.popFirst() else { break }
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
        }
        load = .failed
    }

    func reload() async { await open() }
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

    func flushSave() async {
        saveTask?.cancel()
        await saveIfDue(force: true)
    }

    func retrySave() {
        sync.retry(at: clock())
        scheduleSave()
    }

    private func markEdited() {
        sync.edited(at: clock())
        scheduleSave()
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
            await self?.saveIfDue(force: false)
        }
    }

    private func saveIfDue(force: Bool) async {
        guard let due = sync.nextSaveTime(), force || clock() >= due else { return }
        let data: Data
        do {
            data = try document.encoded()
        } catch {
            // Too big (or otherwise unsavable): take the last edit back and tell the person.
            if let previous = history.undo(current: document.elements) {
                document.elements = previous
                dropMissingSelection()
            }
            say("This Canvas is full. Remove something first.")
            sync.edited(at: clock())
            scheduleSave()
            return
        }
        guard let expected = sync.beginSave(at: clock(), force: true) else { return }
        let result = await source?.saveBoard(roomID: roomID, expectedRevision: expected, document: data) ?? .failed
        sync.finish(result, at: clock())
        scheduleSave()
    }
}
