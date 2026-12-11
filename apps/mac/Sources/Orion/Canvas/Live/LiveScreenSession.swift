import Foundation
import Observation
import OrionAppCore

/// One host → frame command. `id` only goes up, so the web view can send each one once.
struct LiveHostCommand: Equatable {
    enum Action: Equatable {
        case pickMode(enabled: Bool, epoch: Int)
        case selectElement(src: String, epoch: Int)
        case clearSelection
    }

    let id: Int
    let action: Action
}

/// The one live screen on the board: its compiled page, the element that's picked, and the edits so far.
@MainActor
@Observable
final class LiveScreenSession {
    enum State: Equatable {
        case opening, live, stuck, failed(String)
    }

    /// What one tweak did. `.refused` is the sentence Waly can read aloud.
    enum TweakApply: Equatable {
        case applied
        case refused(String)
        case skipped
    }

    let elementID: String
    private(set) var session = ""
    private(set) var document = ""
    private(set) var kind = ""
    private(set) var files: [String: String] = [:]
    /// The file the screen opens on. Tabs put it first, and Download saves it.
    private(set) var entry = ""
    private(set) var editable = false
    private(set) var picked: (src: String, label: String)?
    private(set) var fields: [String: FieldState]?
    /// What the page drew for the picked element: its font, colours and box. Nil until the frame says.
    private(set) var computed: LiveComputed?
    /// The name the picked element is written with, such as "img". Nil until inspected, or on older pages.
    private(set) var tag: String?
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var state: State = .opening
    /// Bumps whenever `document` should be loaded again, including when the HTML text is unchanged.
    private(set) var loadID = 0
    private(set) var hostCommands: [LiveHostCommand] = []
    /// True while the person is using the screen (buttons work) instead of picking an element.
    var usingIt = false {
        didSet {
            guard usingIt != oldValue, state == .live, !closed else { return }
            sendPick(enabled: !usingIt)
        }
    }

    /// The frame asked to go back to sleep. The canvas drops this session; `close` already ran.
    var onSleep: (@MainActor () -> Void)?

    @ObservationIgnored private let roomID: String
    @ObservationIgnored private let boardScreenID: String
    @ObservationIgnored private let boardHTML: String?
    @ObservationIgnored private let engine: any LiveEngine
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var didCloseEngine = false
    @ObservationIgnored private var reloading = false
    @ObservationIgnored private var epoch = 0
    @ObservationIgnored private var nextCommandID = 0
    @ObservationIgnored private var inspectID = 0
    @ObservationIgnored private var lastPickEpoch = -1
    @ObservationIgnored private var selectOnReady: String?
    @ObservationIgnored private var solicitedSrc: String?
    @ObservationIgnored private var pending: Task<Void, Never>?

    init(elementID: String, roomID: String, boardScreenID: String, boardHTML: String?, engine: any LiveEngine) {
        self.elementID = elementID
        self.roomID = roomID
        self.boardScreenID = boardScreenID
        self.boardHTML = boardHTML
        self.engine = engine
    }

    func open() async {
        state = .opening
        let result = await engine.liveOpen(roomID: roomID, boardScreenID: boardScreenID, boardHTML: boardHTML)
        if closed {
            if case .ok(let id, _, _, _, _, _) = result { await closeEngine(id) }
            return
        }
        switch result {
        case .ok(let id, let document, let kind, let files, let entry, let editable):
            session = id
            self.kind = kind
            self.files = files
            self.entry = entry
            self.editable = editable
            self.document = document
            loadID += 1
            state = .live
        case .error(let message):
            state = .failed(message)
        }
    }

    func receive(_ message: LiveFrameMessage) {
        switch message {
        case .ready:
            guard !closed, state == .live else { return }
            sendPick(enabled: !usingIt)
            if let src = selectOnReady {
                selectOnReady = nil
                sendSelect(src)
            }
        case .picked(let src, let label, let epoch, let computed):
            guard !closed, epoch >= lastPickEpoch else { return }
            lastPickEpoch = epoch
            let solicited = solicitedSrc == src
            if solicited { solicitedSrc = nil }
            guard !usingIt || solicited else { return }
            if let computed {
                self.computed = computed
            } else if picked?.src != src {
                self.computed = nil
            }
            if picked?.src != src, !solicited { tag = nil }
            picked = (src, label)
            track { await self.inspect(src: src) }
        case .deselected:
            picked = nil
            fields = nil
            computed = nil
            tag = nil
            selectOnReady = nil
            solicitedSrc = nil
        case .stuck:
            state = .stuck
        case .escape:
            Task { [weak self] in
                guard let self else { return }
                await self.close()
                self.onSleep?()
            }
        case .error(let message):
            state = .failed(message)
        case .goto:
            break
        case .history(let undo):
            track { await self.history(undo: undo) }
        }
    }

    @discardableResult
    func tweak(field: String, value: String, index: Int?) async -> TweakApply {
        guard let src = picked?.src, !session.isEmpty, !closed, editable else { return .skipped }
        let result = await engine.liveTweak(session: session, src: src, field: field, value: value, index: index)
        guard !closed, picked?.src == src else { return .skipped }
        switch result {
        case .ok(let document, let next, let canUndo, let canRedo):
            apply(document: document, src: next, canUndo: canUndo, canRedo: canRedo, label: picked?.label ?? "")
            return .applied
        case .blocked(let reason):
            return .refused(Self.refusal(reason))
        case .error:
            return .refused(Self.refusal("not-found"))
        }
    }

    private static func refusal(_ reason: String) -> String {
        switch reason {
        case "not-literal":
            "This value comes from code, so Orion can't change it directly. Describe the change instead."
        default:
            "Orion can't find this element's code. Describe the change instead."
        }
    }

    func undo() async { await history(undo: true) }
    func redo() async { await history(undo: false) }

    func setCode(_ files: [String: String]) async -> LiveCodeResult {
        guard !session.isEmpty, !closed, editable else { return .error("") }
        let result = await engine.liveSetCode(session: session, files: files)
        guard !closed else { return result }
        if case .ok(let document) = result {
            self.files = files
            picked = nil
            fields = nil
            computed = nil
            tag = nil
            selectOnReady = nil
            solicitedSrc = nil
            self.document = document
            loadID += 1
        }
        return result
    }

    func close() async {
        closed = true
        let id = session
        session = ""
        await closeEngine(id)
    }

    /// Puts the screen back up after it stopped responding. The old engine session is closed first.
    func reload() async {
        guard !closed, !reloading else { return }
        reloading = true
        defer { reloading = false }
        let old = session
        session = ""
        picked = nil
        fields = nil
        computed = nil
        tag = nil
        selectOnReady = nil
        solicitedSrc = nil
        document = ""
        loadID += 1
        state = .opening
        if !old.isEmpty { _ = await engine.liveClose(session: old) }
        guard !closed else { return }
        await open()
    }

    /// Waits until inspect and history work started by `receive` has finished. Tests use this.
    func settled() async { await pending?.value }

    private func history(undo: Bool) async {
        guard !session.isEmpty, !closed else { return }
        let src = picked?.src
        let result = await engine.liveHistory(session: session, undo: undo, src: src)
        guard !closed, picked?.src == src else { return }
        guard case .ok(let document, let next, let canUndo, let canRedo) = result else { return }
        apply(document: document, src: next, canUndo: canUndo, canRedo: canRedo, label: picked?.label ?? "")
    }

    private func inspect(src: String) async {
        inspectID += 1
        let token = inspectID
        let result = await engine.liveInspect(session: session, src: src)
        guard token == inspectID, !closed, picked?.src == src else { return }
        guard case .ok(let fields, let label, let tag) = result else { return }
        self.fields = fields
        self.tag = tag
        picked = (src, label)
    }

    /// Keeps the new byte range. A null `src` means the element is gone, so the old range is not reused.
    private func apply(document: String, src: String?, canUndo: Bool, canRedo: Bool, label: String) {
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.document = document
        loadID += 1
        if let src {
            picked = (src, label)
            fields = nil
            selectOnReady = src
            track { await self.inspect(src: src) }
        } else {
            picked = nil
            fields = nil
            computed = nil
            tag = nil
            selectOnReady = nil
            solicitedSrc = nil
            sendClear()
        }
    }

    private func closeEngine(_ id: String) async {
        guard !didCloseEngine, !id.isEmpty else { return }
        didCloseEngine = true
        _ = await engine.liveClose(session: id)
    }

    private func sendPick(enabled: Bool) {
        epoch += 1
        enqueue(.pickMode(enabled: enabled, epoch: epoch))
    }

    private func sendSelect(_ src: String) {
        epoch += 1
        solicitedSrc = src
        enqueue(.selectElement(src: src, epoch: epoch))
    }

    private func sendClear() { enqueue(.clearSelection) }

    private func enqueue(_ action: LiveHostCommand.Action) {
        nextCommandID += 1
        hostCommands.append(LiveHostCommand(id: nextCommandID, action: action))
    }

    private func track(_ work: @escaping @MainActor () async -> Void) {
        let prior = pending
        let task = Task { @MainActor in
            await prior?.value
            await work()
        }
        pending = task
    }
}

/// The live screen Waly can tweak. The canvas view sets this while that screen is on the board.
@MainActor
enum LiveScreenRegistry {
    static weak var current: LiveScreenSession?
}

/// Owns the single live screen for one board and puts it to sleep when the selection leaves it.
@MainActor
@Observable
final class LiveScreenHost {
    private(set) var session: LiveScreenSession?
    @ObservationIgnored private let store: BoardStore
    @ObservationIgnored private let engine: any LiveEngine

    init(store: BoardStore, engine: any LiveEngine) {
        self.store = store
        self.engine = engine
    }

    func open(_ elementID: String) {
        guard store.tool == .select,
              let element = store.document.element(id: elementID), !element.isDeleted,
              let screenID = BoardFactory.screenID(fromLink: element.link) else { return }
        if let session, session.elementID == elementID {
            switch session.state {
            case .opening, .live, .stuck: return
            case .failed: break
            }
        }
        let previous = session
        let next = LiveScreenSession(
            elementID: elementID, roomID: store.roomID, boardScreenID: screenID,
            boardHTML: store.document.screens.first { $0.id == screenID }?.html, engine: engine)
        next.onSleep = { [weak self, weak next] in
            guard let self, let next, self.session === next else { return }
            self.session = nil
        }
        session = next
        Task {
            await previous?.close()
            guard self.session === next else { return }
            await next.open()
        }
    }

    func closeIfDeselected(_ selection: Set<String>) {
        guard let session, !selection.contains(session.elementID) else { return }
        sleep()
    }

    func sleep() {
        guard let session else { return }
        let closing = session
        self.session = nil
        Task { await closing.close() }
    }
}
