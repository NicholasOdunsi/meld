import CoreGraphics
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
    /// True once the live page has painted. Until then the sleeping picture stays in front, so waking
    /// never shows a blank page. A tweak that reloads the page doesn't cover it again.
    private(set) var hasPainted = false
    /// True while the person is using the screen (buttons work) instead of picking an element.
    var usingIt = false {
        didSet {
            guard usingIt != oldValue, state == .live, !closed else { return }
            sendPick(enabled: !usingIt)
        }
    }

    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    /// The frame asked to go back to sleep. The canvas drops this session; `close` already ran.
    var onSleep: (@MainActor () -> Void)?
    /// Gets the page's own scriptless copy of what it shows now. The web view supplies it.
    @ObservationIgnored var stillProvider: (@MainActor () async -> String?)?
    /// Takes that copy, to become the screen's sleeping picture.
    @ObservationIgnored var onStill: (@MainActor (String) -> Void)?
    /// A button in the page asked for another screen by its key. Only sent while the screen is in use.
    @ObservationIgnored var onGoto: (@MainActor (String) -> Void)?

    @ObservationIgnored private let roomID: String
    /// The screen this session shows ("ds-<id>" for a design screen). Not always the element's own screen.
    @ObservationIgnored let boardScreenID: String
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
    @ObservationIgnored private var stillTask: Task<Void, Never>?
    @ObservationIgnored private static let stillDelay = Duration.milliseconds(800)
    @ObservationIgnored private static let stillTimeout = Duration.seconds(1)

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

    /// The web view says the page has been drawn. Shortly after, the page is copied as the sleeping picture.
    func markPainted() {
        guard !closed else { return }
        hasPainted = true
        stillTask?.cancel()
        stillTask = Task { [weak self] in
            try? await Task.sleep(for: Self.stillDelay)
            guard !Task.isCancelled else { return }
            await self?.captureStill()
        }
    }

    /// Hands the page's current look to `onStill`. Gives up after a second so a stuck page can't hold things up.
    func captureStill() async {
        guard hasPainted, state == .live, let provider = stillProvider, let onStill else { return }
        let html = await Self.first(within: Self.stillTimeout, provider)
        guard let html, !html.isEmpty else { return }
        onStill(html)
    }

    private final class Latch {
        var waiting: CheckedContinuation<String?, Never>?
    }

    /// Whichever finishes first: the work, or the clock.
    private static func first(within limit: Duration, _ work: @escaping @MainActor () async -> String?) async -> String? {
        let latch = Latch()
        return await withCheckedContinuation { continuation in
            latch.waiting = continuation
            func settle(_ result: String?) {
                guard let waiting = latch.waiting else { return }
                latch.waiting = nil
                waiting.resume(returning: result)
            }
            Task { @MainActor in settle(await work()) }
            Task { @MainActor in
                try? await Task.sleep(for: limit)
                settle(nil)
            }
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
                await self.captureStill()
                await self.close()
                self.onSleep?()
            }
        case .error(let message):
            state = .failed(message)
        case .goto(let key):
            guard !closed, usingIt else { return }
            onGoto?(key)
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
        stillTask?.cancel()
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
        hasPainted = false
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

/// What a screen's play button shows.
enum ScreenPlayState: Equatable {
    /// Asleep, or awake and picking elements to tweak. Pressing it uses the screen.
    case play
    /// Awake and being used. Pressing it goes back to tweaking.
    case stop
}

/// The live screen Waly can tweak. The canvas view sets this while that screen is on the board.
@MainActor
enum LiveScreenRegistry {
    static weak var current: LiveScreenSession?
}

/// Owns the single live screen for one board and puts it to sleep when the selection leaves it.
/// While a screen is in use, its buttons can open other screens in the same element's box.
@MainActor
@Observable
final class LiveScreenHost {
    private(set) var session: LiveScreenSession?
    /// Where the playing element has got to after its buttons were followed. Nil on a fresh wake.
    private(set) var route: ScreenPlayRoute?
    /// The live page's own size when its shape doesn't match the element's box; the page letterboxes.
    private(set) var pageSize: CGSize?
    @ObservationIgnored private let store: BoardStore
    @ObservationIgnored private let engine: any LiveEngine
    /// A live screen's page, as the sleeping picture for the board screen with this id.
    @ObservationIgnored var onStill: (@MainActor (_ boardScreenID: String, _ html: String) -> Void)?
    /// The project's design screens, to follow a button's key. The canvas view supplies them.
    @ObservationIgnored var screens: @MainActor () -> [StreamScreen] = { [] }
    /// The screen a folded flow card shows, as a board screen id. Nil for anything else. The canvas view supplies it.
    @ObservationIgnored var flowHome: @MainActor (BoardElement) -> String? = { _ in nil }

    init(store: BoardStore, engine: any LiveEngine) {
        self.store = store
        self.engine = engine
    }

    /// Double-click: wakes the screen so a click picks an element to tweak. Only while Select is the tool.
    func open(_ elementID: String) {
        guard store.tool == .select else { return }
        wake(elementID, usingIt: false)
    }

    /// What a screen's play button shows: play until the screen is awake and being used, then stop.
    func playState(of elementID: String) -> ScreenPlayState {
        guard let session, session.elementID == elementID, !session.isFailed else { return .play }
        return session.usingIt ? .stop : .play
    }

    /// True while ‹ has somewhere to go for this element.
    func canGoBack(_ elementID: String) -> Bool {
        guard let session, session.elementID == elementID, let route else { return false }
        return route.canGoBack
    }

    /// The play button. A sleeping screen wakes straight into use-it mode; an awake one flips between
    /// use-it and tweak mode. Stopping on another screen goes back to the element's own screen, in
    /// tweak mode. The screen is selected so its tweak panel follows, and Select becomes the tool.
    func togglePlay(_ elementID: String) {
        if let session, session.elementID == elementID, !session.isFailed {
            if session.usingIt, let route, route.current != route.home {
                self.route = nil
                show(route.home, on: elementID, usingIt: false)
                return
            }
            if session.usingIt { route = nil }
            session.usingIt.toggle()
            return
        }
        store.tool = .select
        store.select([elementID])
        wake(elementID, usingIt: true)
    }

    /// ‹: the screen before, in the same box.
    func back(_ elementID: String) {
        guard let session, session.elementID == elementID, var route, let previous = route.goBack() else { return }
        self.route = route
        show(previous, on: elementID, usingIt: true)
    }

    /// Plays the element from its own screen again, whatever was live on it.
    func playFromStart(_ elementID: String) {
        guard let element = store.document.element(id: elementID), !element.isDeleted,
              let home = homeScreen(of: element) else { return }
        store.tool = .select
        store.select([elementID])
        route = nil
        show(home, on: elementID, usingIt: true)
    }

    /// A button in the live screen asked for another screen by its key. A key with no built screen
    /// says so on the board instead.
    func follow(_ key: String, from source: LiveScreenSession) {
        guard session === source, source.usingIt else { return }
        guard let target = ScreenPlayRoute.target(forKey: key, among: screens()) else {
            store.say(ScreenPlayRoute.deadLinkMessage)
            return
        }
        let boardID = ScreenPlayRoute.boardScreenID(for: target)
        var next = route ?? ScreenPlayRoute(home: source.boardScreenID)
        guard boardID != next.current else { return }
        next.go(to: boardID)
        route = next
        show(boardID, on: source.elementID, usingIt: true)
    }

    func closeIfDeselected(_ selection: Set<String>) {
        guard let session, !selection.contains(session.elementID) else { return }
        sleep()
    }

    /// Puts the screen to sleep. Its page is copied first, so the picture it sleeps with is how it was left.
    func sleep() {
        guard let closing = session else { return }
        Task {
            await closing.captureStill()
            if self.session === closing {
                self.session = nil
                self.route = nil
                self.pageSize = nil
            }
            await closing.close()
        }
    }

    /// The element's own screen: its screen link, or the screen a folded flow card shows.
    private func homeScreen(of element: BoardElement) -> String? {
        BoardFactory.screenID(fromLink: element.link) ?? flowHome(element)
    }

    private func wake(_ elementID: String, usingIt: Bool) {
        guard let element = store.document.element(id: elementID), !element.isDeleted,
              let home = homeScreen(of: element) else { return }
        if let session, session.elementID == elementID, !session.isFailed { return }
        route = nil
        show(home, on: elementID, usingIt: usingIt)
    }

    /// Opens `boardScreenID` live in the element's box and closes whatever was live before.
    private func show(_ boardScreenID: String, on elementID: String, usingIt: Bool) {
        guard let element = store.document.element(id: elementID), !element.isDeleted else { return }
        let previous = session
        let next = LiveScreenSession(
            elementID: elementID, roomID: store.roomID, boardScreenID: boardScreenID,
            boardHTML: store.document.screens.first { $0.id == boardScreenID }?.html, engine: engine)
        // Set before opening, so the page's first "ready" already asks for the right mode.
        next.usingIt = usingIt
        next.onSleep = { [weak self, weak next] in
            guard let self, let next, self.session === next else { return }
            self.session = nil
            self.route = nil
            self.pageSize = nil
        }
        next.onGoto = { [weak self, weak next] key in
            guard let self, let next else { return }
            self.follow(key, from: next)
        }
        // Only the element's own linked screen becomes its sleeping picture.
        if boardScreenID == BoardFactory.screenID(fromLink: element.link) {
            next.onStill = { [weak self] html in self?.onStill?(boardScreenID, html) }
        }
        pageSize = Self.pageSize(of: boardScreenID, in: element, screens: screens())
        session = next
        Task {
            await previous?.close()
            guard self.session === next else { return }
            await next.open()
        }
    }

    /// A design screen shown in an element that isn't its own keeps its own size when the shapes differ.
    private static func pageSize(of boardScreenID: String, in element: BoardElement, screens: [StreamScreen]) -> CGSize? {
        guard boardScreenID != BoardFactory.screenID(fromLink: element.link),
              let screen = screens.first(where: { ScreenPlayRoute.boardScreenID(for: $0) == boardScreenID }) else { return nil }
        return ScreenPlayRoute.pageSize(content: BoardScreenFrames.size(for: screen.formFactor),
                                        box: BoardGeometry.box(of: element).size)
    }
}
