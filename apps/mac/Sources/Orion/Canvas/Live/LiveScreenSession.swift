import CoreGraphics
import Foundation
import Observation
import OrionAppCore
import OrionDesignSystem

/// One host → frame command. `id` only goes up, so the web view can send each one once.
struct LiveHostCommand: Equatable {
    enum Action: Equatable {
        case pickMode(enabled: Bool, epoch: Int)
        case selectElement(src: String, epoch: Int)
        case clearSelection
        case flowBack(String)
        case flowGo(String)
        case flowUpdate(String, String)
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
    /// Stable for the view that hosts this page, so a swap reuses the web view instead of building another.
    var viewID: ObjectIdentifier { ObjectIdentifier(self) }
    /// Bumps whenever `document` should be loaded again, including when the HTML text is unchanged.
    private(set) var loadID = 0
    private(set) var hostCommands: [LiveHostCommand] = []
    /// True once the live page has painted. Until then the sleeping picture stays in front, so waking
    /// never shows a blank page. A tweak that reloads the page doesn't cover it again.
    private(set) var hasPainted = false
    /// True while the person is using the screen (buttons work) instead of picking an element.
    var usingIt = false {
        didSet {
            guard usingIt != oldValue, state == .live, !isClosed else { return }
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
    /// The web view has drawn the page. The host swaps to this session once that happens.
    @ObservationIgnored var onPainted: (@MainActor () -> Void)?
    /// `open` or the page itself failed. The host keeps the screen that's already up.
    @ObservationIgnored var onFailed: (@MainActor () -> Void)?

    @ObservationIgnored private let roomID: String
    /// The screen this session shows ("ds-<id>" for a design screen). Not always the element's own screen.
    private(set) var boardScreenID: String
    @ObservationIgnored var flowTargets: [LiveWarmTarget] = []
    @ObservationIgnored var onColdFlow: (@MainActor ([LiveWarmTarget]) -> Void)?
    @ObservationIgnored var onFlowMoved: (@MainActor (String) -> Void)?
    @ObservationIgnored private var waitingForFlowMove = false
    @ObservationIgnored private var members: [String: LiveFlowReply.Member] = [:]
    @ObservationIgnored private var undoFlags: [String: (Bool, Bool)] = [:]
    var inFlow: Bool { !members.isEmpty }

    func containsScreen(_ id: String) -> Bool { id == boardScreenID || members[id] != nil }

    func flowBack(to id: String) { enqueue(.flowBack(id)) }
    func flowGo(to id: String) { enqueue(.flowGo(id)) }

    var versionPages: [DesignVersionRefresh.Page] {
        if !inFlow { return [.init(boardScreenID: boardScreenID, loadedVersionID: loadedVersionID)] }
        return members.values.map { .init(boardScreenID: $0.boardScreenId, loadedVersionID: $0.versionId.uuidString) }
    }

    /// The design version this page loaded. Nil until `open` finishes, and cleared while it reloads.
    @ObservationIgnored private(set) var loadedVersionID: String?
    /// False while this page is being replaced, so its old copy cannot become the new version's picture.
    @ObservationIgnored private var acceptsStill = true
    @ObservationIgnored private let boardHTML: String?
    /// The version the board thinks this screen is. Nil asks the page to read the current one.
    @ObservationIgnored private var versionHint: String?
    /// Set when a tap claims this page, including one that was only being warmed up.
    @ObservationIgnored private var wantsNow = false
    @ObservationIgnored private let engine: any LiveEngine
    @ObservationIgnored private(set) var isClosed = false
    @ObservationIgnored let runtimes: RuntimeStore
    @ObservationIgnored private let documents: ScreenDocumentStore
    @ObservationIgnored private var attachment: Task<Void, Never>?
    @ObservationIgnored private var paintTimeout: Task<Void, Never>?
    @ObservationIgnored private var externalHash: String?
    @ObservationIgnored private var ready = false
    /// One open at a time. A pre-warmed page and the hop that claims it share this.
    @ObservationIgnored private var openTask: Task<Void, Never>?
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

    init(elementID: String, roomID: String, boardScreenID: String, boardHTML: String?, versionID: String? = nil,
         engine: any LiveEngine, documents: ScreenDocumentStore = .shared, runtimes: RuntimeStore = .shared) {
        self.documents = documents
        self.runtimes = runtimes
        self.elementID = elementID
        self.roomID = roomID
        self.boardScreenID = boardScreenID
        self.boardHTML = boardHTML
        self.versionHint = versionID
        self.engine = engine
    }

    /// `urgent` is a tap. A page opened only to be ready passes false, and a later tap
    /// pulls that open in front of the other warm-ups instead of waiting for them.
    func open(urgent: Bool = true) async {
        if urgent { wantsNow = true }
        if let openTask {
            if wantsNow, !inFlow { await engine.liveBoost(boardScreenID: boardScreenID) }
            await openTask.value
            return
        }
        let task = Task { @MainActor in
            guard !Task.isCancelled, !self.isClosed else { return }
            await self.performOpen()
        }
        openTask = task
        await task.value
    }

    private func cachedPage(_ versionID: String?) async -> CachedScreenDocument? {
        guard let version = versionID.flatMap(UUID.init(uuidString:)),
              let page = await documents.read(versionID: version),
              await runtimes.contains(page.runtimeHash) else { return nil }
        return page
    }

    /// Load behind the single page, starting on the same screen.
    fileprivate func prepareFlow(_ request: [LiveWarmTarget]) {
        flowTargets = request
        usingIt = true
        openTask = Task {
            let opened = await openFlow(request)
            if !opened, !isClosed { onFailed?() }
        }
    }

    /// The first iframe has painted. Only the requested move can finish this hop.
    fileprivate func startFlow(at id: String) -> Bool {
        guard hasPainted, state == .live, !isClosed, let member = members[id] else { return false }
        flowTargets = []
        guard id != boardScreenID else { return true }
        waitingForFlowMove = true
        hasPainted = false
        activate(member)
        flowGo(to: id)
        waitForPaint()
        return true
    }

    private func openFlow(_ request: [LiveWarmTarget]) async -> Bool {
        guard !Task.isCancelled, !isClosed,
              let reply = await engine.liveOpenFlow(roomID: roomID, targets: request),
              let first = reply.screens.first else { return false }
        guard usingIt, reply.screens.map(\.boardScreenId) == request.map(\.boardScreenID),
              zip(reply.screens, request).allSatisfy({ member, target in
                  member.document != nil || (target.cached?.runtimeHash == member.runtimeHash
                      && target.versionID.flatMap(UUID.init(uuidString:)) == member.versionId)
              }),
              await runtimes.ensure(first.runtimeHash, fetch: { [engine] in await engine.liveRuntime() }),
              !Task.isCancelled, !isClosed else {
            for member in reply.screens { _ = await engine.liveClose(session: member.session) }
            return false
        }
        for member in reply.screens { members[member.boardScreenId] = member }
        activate(first)
        show(reply.host, hash: first.runtimeHash)
        for member in reply.screens {
            guard let html = member.document else { continue }
            let page = CachedScreenDocument(runtimeHash: member.runtimeHash, document: html, kind: member.kind,
                                            files: member.files, entry: member.entry, editable: member.editable)
            await documents.save(page, versionID: member.versionId)
        }
        return true
    }

    private func activate(_ member: LiveFlowReply.Member) {
        if !session.isEmpty {
            members[boardScreenID]?.files = files
            undoFlags[boardScreenID] = (canUndo, canRedo)
        }
        inspectID += 1
        receive(.deselected)
        boardScreenID = member.boardScreenId
        loadedVersionID = member.versionId.uuidString.lowercased()
        versionHint = loadedVersionID
        session = member.session
        kind = member.kind
        files = member.files
        entry = member.entry
        editable = member.editable
        (canUndo, canRedo) = undoFlags[boardScreenID] ?? (false, false)
    }

    private func performOpen() async {
        state = .opening
        let cached = await cachedPage(versionHint)
        if usingIt, !flowTargets.isEmpty {
            var request = flowTargets
            request[0].cached = cached
            for index in request.indices.dropFirst() {
                request[index].cached = await cachedPage(request[index].versionID)
            }
            guard !isClosed, !Task.isCancelled else { return }
            flowTargets = []
            if request.allSatisfy({ $0.cached != nil }) {
                if await openFlow(request) { return }
            } else if usingIt {
                onColdFlow?(request)
            }
        }

        if let version = versionHint.flatMap(UUID.init(uuidString:)), let page = cached {
            guard !isClosed, !Task.isCancelled else { return }
            kind = page.kind
            files = page.files
            entry = page.entry
            editable = page.editable
            show(page.document, hash: page.runtimeHash)
            attachment = Task { await self.requestOpen(external: true, cached: version) }
            return
        }
        await requestOpen(external: true)
    }

    private func requestOpen(external: Bool, cached: UUID? = nil) async {
        guard !isClosed, !Task.isCancelled else { return }
        let result = await engine.liveOpen(
            roomID: roomID, boardScreenID: boardScreenID, boardHTML: boardHTML,
            versionID: versionHint, urgent: wantsNow, external: external, documentless: cached != nil)
        switch result {
        case .ok(let id, let html, let kind, let files, let entry, let editable, let version, let hash):
            guard !isClosed, !Task.isCancelled else {
                _ = await engine.liveClose(session: id)
                return
            }
            if let hash, html != nil {
                let available = await runtimes.ensure(hash) { [engine] in await engine.liveRuntime() }
                guard available, !isClosed, !Task.isCancelled else {
                    _ = await engine.liveClose(session: id)
                    if external { await requestOpen(external: false) }
                    return
                }
            }
            if let html {
                show(html, hash: hash)
            } else if cached == nil || cached != version {
                _ = await engine.liveClose(session: id)
                if external { await requestOpen(external: false) }
                return
            }
            session = id
            self.kind = kind
            self.files = files
            self.entry = entry
            self.editable = editable
            if let version, let hash, let html {
                let page = CachedScreenDocument(runtimeHash: hash, document: html, kind: kind, files: files, entry: entry, editable: editable)
                await documents.save(page, versionID: version)
            }
        case .error(let message):
            guard !isClosed, !Task.isCancelled else { return }
            if document.isEmpty {
                state = .failed(message)
                onFailed?()
            } else {
                editable = false
            }
        }
    }

    private func show(_ html: String, hash: String?) {
        document = html
        loadID += 1
        state = .live
        externalHash = hash
        hasPainted = false
        ready = false
        waitForPaint()
    }

    private func waitForPaint() {
        paintTimeout?.cancel()
        guard externalHash != nil else { return }
        paintTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.retryInline(rejectRuntime: false)
        }
    }

    /// Opens the page again with the runtime inside it. Only a runtime that failed to load is
    /// set aside for the rest of the run; a slow first paint just retries this page.
    private func retryInline(rejectRuntime: Bool) {
        guard let hash = externalHash, !isClosed else { return }
        // A hidden host can be dropped. The single page is still playing.
        if inFlow, !flowTargets.isEmpty {
            onFailed?()
            return
        }
        externalHash = nil
        paintTimeout?.cancel()
        attachment?.cancel()
        let old = detachSessions()
        document = ""
        loadID += 1
        hasPainted = false
        state = .opening
        openTask = Task {
            if rejectRuntime { await runtimes.reject(hash) }
            for id in old { _ = await engine.liveClose(session: id) }
            await requestOpen(external: false)
        }
    }

    /// The web view says the page has been drawn. Shortly after, the page is copied as the sleeping picture.
    func markPainted() {
        guard !isClosed, state != .opening, !waitingForFlowMove else { return }
        if ready { paintTimeout?.cancel() }
        let firstPaint = !hasPainted
        hasPainted = true
        if firstPaint { onPainted?() }
        stillTask?.cancel()
        stillTask = Task { [weak self] in
            try? await Task.sleep(for: Self.stillDelay)
            guard !Task.isCancelled else { return }
            await self?.captureStill()
        }
    }

    /// Hands the page's current look to `onStill`. Gives up after a second so a stuck page can't hold things up.
    func noteLoadedVersion(_ versionID: String?) { loadedVersionID = versionID }

    func suppressStill() { acceptsStill = false }

    func allowStill() { acceptsStill = true }

    func captureStill() async {
        guard acceptsStill, hasPainted, state == .live, let provider = stillProvider, let onStill else { return }
        let screen = boardScreenID
        let html = await Self.first(within: Self.stillTimeout, provider)
        guard acceptsStill, screen == boardScreenID, let html, !html.isEmpty else { return }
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
            guard !isClosed, state == .live else { return }
            ready = true
            if hasPainted { paintTimeout?.cancel() }
            sendPick(enabled: !usingIt)
            if let src = selectOnReady {
                selectOnReady = nil
                sendSelect(src)
            }
        case .picked(let src, let label, let epoch, let computed):
            guard !isClosed, epoch >= lastPickEpoch else { return }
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
            guard !isClosed, state != .opening else { return }
            if inFlow {
                retryInline(rejectRuntime: false)
                return
            }
            if externalHash != nil, !ready {
                retryInline(rejectRuntime: true)
                return
            }
            state = .failed(message)
            onFailed?()
        case .flowMoved(let id):
            guard !isClosed, usingIt, let member = members[id] else { return }
            if waitingForFlowMove {
                guard id == boardScreenID else { return }
                waitingForFlowMove = false
                sendPick(enabled: false)
                markPainted()
                return
            }
            guard id != boardScreenID else { return }
            onFlowMoved?(id)
            activate(member)
            sendPick(enabled: false)
            markPainted()
        case .goto(let key):
            guard !isClosed, usingIt else { return }
            onGoto?(key)
        case .history(let undo):
            track { await self.history(undo: undo) }
        }
    }

    @discardableResult
    func tweak(field: String, value: String, index: Int?) async -> TweakApply {
        if session.isEmpty { await attachment?.value }
        guard let src = picked?.src, !session.isEmpty, !isClosed, editable else { return .skipped }
        let editing = session
        let result = await engine.liveTweak(session: session, src: src, field: field, value: value, index: index)
        guard !isClosed, editing == session, picked?.src == src else { return .skipped }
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
        if session.isEmpty { await attachment?.value }
        guard !session.isEmpty, !isClosed, editable else { return .error("") }
        let editing = session
        let result = await engine.liveSetCode(session: session, files: files)
        guard !isClosed, editing == session else { return result }
        if case .ok(let document) = result {
            self.files = files
            picked = nil
            fields = nil
            computed = nil
            tag = nil
            selectOnReady = nil
            solicitedSrc = nil
            updateDocument(document)
        }
        return result
    }

    private func updateDocument(_ html: String) {
        if inFlow {
            hostCommands.removeAll()
            enqueue(.flowUpdate(boardScreenID, html))
        } else {
            document = html
            loadID += 1
        }
    }

    private func detachSessions() -> [String] {
        let ids = inFlow ? members.values.map(\.session) : [session].filter { !$0.isEmpty }
        session = ""
        waitingForFlowMove = false
        members = [:]
        undoFlags = [:]
        return ids
    }

    func close() async {
        isClosed = true
        stillTask?.cancel()
        cancelOpen()
        for id in detachSessions() { _ = await engine.liveClose(session: id) }
    }

    /// Puts the screen back up after it stopped responding. The old engine session is closed first.
    /// `versionID` is the version to open; nil reads whatever is current.
    func reload(versionID: String? = nil) async {
        guard !isClosed, !reloading else { return }
        cancelOpen()
        reloading = true
        defer { reloading = false }
        let old = detachSessions()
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
        versionHint = versionID
        for id in old { _ = await engine.liveClose(session: id) }
        guard !isClosed else { return }
        openTask = nil
        await open(urgent: true)
    }

    /// Waits until inspect and history work started by `receive` has finished. Tests use this.
    func settled() async { await pending?.value }

    private func history(undo: Bool) async {
        guard !session.isEmpty, !isClosed else { return }
        let src = picked?.src
        let editing = session
        let result = await engine.liveHistory(session: session, undo: undo, src: src)
        guard !isClosed, editing == session, picked?.src == src else { return }
        guard case .ok(let document, let next, let canUndo, let canRedo) = result else { return }
        apply(document: document, src: next, canUndo: canUndo, canRedo: canRedo, label: picked?.label ?? "")
    }

    private func inspect(src: String) async {
        if session.isEmpty { await attachment?.value }
        guard !session.isEmpty, !isClosed, picked?.src == src else { return }
        inspectID += 1
        let token = inspectID
        let result = await engine.liveInspect(session: session, src: src)
        guard token == inspectID, !isClosed, picked?.src == src else { return }
        guard case .ok(let fields, let label, let tag) = result else { return }
        self.fields = fields
        self.tag = tag
        picked = (src, label)
    }

    /// Keeps the new byte range. A null `src` means the element is gone, so the old range is not reused.
    private func apply(document: String, src: String?, canUndo: Bool, canRedo: Bool, label: String) {
        self.canUndo = canUndo
        self.canRedo = canRedo
        updateDocument(document)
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

    private func cancelOpen() {
        openTask?.cancel()
        attachment?.cancel()
        paintTimeout?.cancel()
        externalHash = nil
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
/// A hop keeps the page that's up until the next one has painted, then swaps. Up to two neighbours
/// are opened ahead of time so the next tap doesn't wait on the engine.
@MainActor
@Observable
final class LiveScreenHost {
    /// How many screens to open ahead of the one on screen.
    static let preparedLimit = 2

    private(set) var session: LiveScreenSession?
    /// The page opening behind the one on screen. Nil when nothing is on its way.
    private(set) var incoming: LiveScreenSession?
    /// The page that just left, kept for the cross-fade, then closed or kept warm.
    private(set) var retiring: LiveScreenSession?
    /// Neighbours already opening, so the next tap can swap without waiting. At most `preparedLimit`.
    private(set) var prepared: [LiveScreenSession] = []
    /// Set when the page on the way fails. The screen that's up stays; the pill reads this.
    private(set) var navigationError: String?
    /// True from the moment a tap asks for another screen until that screen is on the card, or the hop fails.
    private(set) var navigating = false
    /// Where the playing element has got to after its buttons were followed. Nil on a fresh wake.
    private(set) var route: ScreenPlayRoute?
    /// The live page's own size when its shape doesn't match the element's box; the page letterboxes.
    private(set) var pageSize: CGSize?

    /// Pages the board mounts, back to front. The one on screen is last.
    var mountedPages: [LiveScreenSession] {
        var pages: [LiveScreenSession] = []
        func add(_ page: LiveScreenSession?) {
            guard let page, !page.isClosed, !pages.contains(where: { $0 === page }) else { return }
            pages.append(page)
        }
        if let preparingFlow, preparingFlow.state == .live { add(preparingFlow) }
        for page in prepared { add(page) }
        add(incoming)
        add(retiring)
        add(session)
        return pages
    }
    @ObservationIgnored private let store: BoardStore
    @ObservationIgnored private let documents: ScreenDocumentStore
    @ObservationIgnored private let runtimes: RuntimeStore
    @ObservationIgnored private let engine: any LiveEngine
    /// A live screen's page, as the sleeping picture for the board screen with this id.
    @ObservationIgnored var onStill: (@MainActor (_ boardScreenID: String, _ html: String, _ loadedVersionID: String?) -> Void)?
    /// The project's design screens, to follow a button's key. The canvas view supplies them.
    @ObservationIgnored var screens: @MainActor () -> [StreamScreen] = { [] }
    /// The project's flows, so playing one screen can warm the rest of its flow. The canvas view supplies them.
    @ObservationIgnored var flows: @MainActor () -> [StreamFlow] = { [] }
    /// The screen a folded flow card shows, as a board screen id. Nil for anything else. The canvas view supplies it.
    @ObservationIgnored var flowHome: @MainActor (BoardElement) -> String? = { _ in nil }
    /// Applied when the page on the way has painted.
    @ObservationIgnored private var pending: Arrival?
    /// Screens whose page is already being reloaded, so a second notice doesn't open it twice.
    @ObservationIgnored private var reopening: Set<String> = []
    /// The flow screens last handed to the page to read ahead. Cleared when play stops.
    @ObservationIgnored private var warmedFlow: String?
    /// Survives single-page hops while the other screens compile.
    private(set) var preparingFlow: LiveScreenSession?
    @ObservationIgnored private var backTarget: String?

    private struct Arrival {
        var route: ScreenPlayRoute?
        var pageSize: CGSize?
    }

    init(store: BoardStore, engine: any LiveEngine, documents: ScreenDocumentStore = .shared, runtimes: RuntimeStore = .shared) {
        self.documents = documents
        self.runtimes = runtimes
        self.store = store
        self.engine = engine
    }

    /// The old double-click path. It plays, the same as ▶. Edit is what opens the tweak panel.
    func open(_ elementID: String) {
        guard store.tool == .select else { return }
        use(elementID)
    }

    /// Double-click: uses the screen, the same as ▶ on a sleeping screen. Stays in use if it already is.
    func use(_ elementID: String) {
        if let session, session.elementID == elementID, !session.isFailed {
            if !session.usingIt { resumePlay(session) }
            return
        }
        store.tool = .select
        store.select([elementID])
        wake(elementID, usingIt: true)
    }

    /// Plays one chosen screen of a card in use-it mode: a map node, or the app's first screen.
    func use(_ elementID: String, on boardScreenID: String) {
        store.tool = .select
        store.select([elementID])
        if let session, session.elementID == elementID, session.containsScreen(boardScreenID), !session.isFailed {
            if !session.usingIt { resumePlay(session) }
            if session.boardScreenID != boardScreenID { session.flowGo(to: boardScreenID) }
            return
        }
        let painted = session?.elementID == elementID && session?.hasPainted == true && session?.isFailed != true
        show(boardScreenID, on: elementID, usingIt: true, route: nil, buffer: painted)
    }

    private func resumePlay(_ page: LiveScreenSession) {
        if !page.inFlow, !flowMembers(startingAt: page.boardScreenID).isEmpty {
            show(page.boardScreenID, on: page.elementID, usingIt: true, route: nil, buffer: false)
        } else {
            page.usingIt = true
            refreshPrepared()
        }
    }

    /// Edit: opens the tweak panel and element picking. A screen already open stays on its page.
    func edit(_ elementID: String) {
        discardFlow()
        store.tool = .select
        store.select([elementID])
        if let session, session.elementID == elementID, !session.isFailed {
            dropIncoming()
            navigationError = nil
            navigating = false
            releasePrepared()
            session.usingIt = false
            return
        }
        wake(elementID, usingIt: false)
    }

    /// What a screen's play button shows: play until the screen is awake and being used, then stop.
    /// A hop keeps stop for the whole navigation, including while the next page is still opening.
    func playState(of elementID: String) -> ScreenPlayState {
        if incoming?.elementID == elementID { return .stop }
        guard let session, session.elementID == elementID, !session.isFailed else { return .play }
        return session.usingIt ? .stop : .play
    }

    /// True while ‹ has somewhere to go for this element.
    func canGoBack(_ elementID: String) -> Bool {
        guard let session, session.elementID == elementID, session.usingIt, let route else { return false }
        return route.canGoBack
    }

    /// The play button. A sleeping screen wakes straight into use-it mode; an awake one flips between
    /// use-it and tweak mode. Stopping on another screen goes back to the element's own screen, in
    /// tweak mode. The screen is selected so its tweak panel follows, and Select becomes the tool.
    func togglePlay(_ elementID: String) {
        if let session, session.elementID == elementID, !session.isFailed {
            guard session.usingIt else {
                resumePlay(session)
                return
            }
            if session.inFlow || !session.flowTargets.isEmpty || preparingFlow != nil {
                show(route?.home ?? session.boardScreenID, on: elementID, usingIt: false, route: nil, buffer: false)
                return
            }
            if let route, route.current != route.home {
                let home = route.home
                let painted = session.hasPainted
                show(home, on: elementID, usingIt: false, route: nil, buffer: painted)
                return
            }
            dropIncoming()
            navigationError = nil
            navigating = false
            route = nil
            releasePrepared()
            session.usingIt = false
            return
        }
        store.tool = .select
        store.select([elementID])
        wake(elementID, usingIt: true)
    }

    /// ‹: the screen before, in the same box. The page that's up stays until the previous one has painted.
    func back(_ elementID: String) {
        guard let session, session.elementID == elementID, var route, let previous = route.goBack() else { return }
        if session.inFlow, session.containsScreen(previous) {
            guard backTarget == nil else { return }
            backTarget = previous
            session.flowBack(to: previous)
            return
        }
        show(previous, on: elementID, usingIt: true, route: route, buffer: true)
    }

    /// Opens `boardScreenID` for tweaking. An open flow map stays as it is; this only changes the page.
    /// The same element can already be live on another screen: that page stays up until this one paints.
    func focus(_ elementID: String, on boardScreenID: String) {
        guard let element = store.document.element(id: elementID), !element.isDeleted else { return }
        store.tool = .select
        store.select([elementID])
        if let session, session.elementID == elementID, session.boardScreenID == boardScreenID, !session.isFailed {
            discardFlow()
            session.usingIt = false
            return
        }
        let painted = session?.elementID == elementID && session?.hasPainted == true && session?.isFailed != true
        show(boardScreenID, on: elementID, usingIt: false, route: nil, buffer: painted)
    }

    /// Plays the element from its own screen again, whatever was live on it.
    func playFromStart(_ elementID: String) {
        guard let element = store.document.element(id: elementID), !element.isDeleted,
              let home = homeScreen(of: element) else { return }
        store.tool = .select
        store.select([elementID])
        let painted = session?.elementID == elementID && session?.hasPainted == true && session?.isFailed != true
        show(home, on: elementID, usingIt: true, route: nil, buffer: painted)
    }

    /// A button in the live screen asked for another screen by its key. A key with no built screen
    /// says so on the board instead. The page that's up stays until the next one has painted.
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
        show(boardID, on: source.elementID, usingIt: true, route: next, buffer: true, fromGoto: true)
    }

    func closeIfDeselected(_ selection: Set<String>) {
        guard let session, !selection.contains(session.elementID) else { return }
        sleep()
    }

    /// Puts the screen to sleep. Its page is copied first, so the picture it sleeps with is how it was left.
    func sleep() {
        discardFlow()
        let closing = session
        let extras = hiddenSessions(except: closing)
        incoming = nil
        pending = nil
        retiring = nil
        prepared = []
        navigationError = nil
        navigating = false
        warmedFlow = nil
        guard let closing else {
            Task { for item in extras { await item.close() } }
            return
        }
        Task {
            await closing.captureStill()
            if self.session === closing {
                self.session = nil
                self.route = nil
                self.pageSize = nil
            }
            await closing.close()
            for item in extras where item !== closing {
                await item.close()
            }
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
        show(home, on: elementID, usingIt: usingIt, route: nil, buffer: false)
    }

    /// Opens `boardScreenID` in the element's box. A buffered hop keeps the current page up until the
    /// next one has painted, and only then closes it. Waking from sleep replaces the page straight away.
    private func show(_ boardScreenID: String, on elementID: String, usingIt: Bool, route nextRoute: ScreenPlayRoute?,
                      buffer: Bool, fromGoto: Bool = false) {
        guard let element = store.document.element(id: elementID), !element.isDeleted else { return }
        let size = Self.pageSize(of: boardScreenID, in: element, screens: screens())
        if let flow = preparingFlow {
            if !usingIt || nextRoute == nil || !flow.flowTargets.contains(where: { $0.boardScreenID == boardScreenID }) {
                discardFlow()
            } else if fromGoto, flow.startFlow(at: boardScreenID) {
                preparingFlow = nil
                backTarget = nil
                connect(flow, element: element)
                beginHop(flow, route: nextRoute, pageSize: size)
                return
            }
        }
        let targets = usingIt && nextRoute == nil ? flowMembers(startingAt: boardScreenID) : []
        let next = (targets.isEmpty ? claimPrepared(boardScreenID) : nil)
            ?? makeSession(elementID: elementID, boardScreenID: boardScreenID)
        next.flowTargets = targets
        backTarget = nil
        // Set before opening, so the page's first "ready" already asks for the right mode.
        next.usingIt = usingIt
        connect(next, element: element)
        let keepUp = buffer && session?.elementID == elementID && session?.isFailed != true
            && session?.isClosed != true && session !== next
        if keepUp {
            beginHop(next, route: nextRoute, pageSize: size)
        } else {
            presentNow(next, route: nextRoute, pageSize: size)
        }
    }

    private func beginHop(_ next: LiveScreenSession, route: ScreenPlayRoute?, pageSize: CGSize?) {
        navigationError = nil
        dropIncoming()
        pending = Arrival(route: route, pageSize: pageSize)
        incoming = next
        if next.hasPainted, !next.isClosed, (next.state == .live || next.state == .stuck) {
            commitHop(next)
            return
        }
        navigating = true
        Task { await self.openAndFinish(next) }
    }

    private func openAndFinish(_ next: LiveScreenSession) async {
        await next.open(urgent: true)
        if !next.isFailed { opened(next) }
        guard incoming === next, !next.isFailed, !next.isClosed else { return }
        if next.hasPainted { commitHop(next) }
    }

    /// The next page is on screen. The one it replaced stays through the cross-fade, then closes.
    private func commitHop(_ next: LiveScreenSession) {
        guard incoming === next, next.hasPainted, !next.isFailed, !next.isClosed else { return }
        guard next.state == .live || next.state == .stuck else { return }
        let arrival = pending
        let previous = session
        incoming = nil
        pending = nil
        navigationError = nil
        navigating = false
        route = arrival?.route
        pageSize = arrival?.pageSize
        session = next
        if let previous, previous !== next {
            retiring = previous
            Task { await self.retire(previous) }
        }
        refreshPrepared()
    }

    private func failIncoming(_ next: LiveScreenSession) {
        guard incoming === next else { return }
        let message: String
        if case .failed(let text) = next.state, !text.isEmpty {
            message = text
        } else {
            message = "This screen could not be loaded."
        }
        incoming = nil
        pending = nil
        navigationError = message
        navigating = false
        Task { await next.close() }
    }

    private func retire(_ previous: LiveScreenSession) async {
        try? await Task.sleep(for: .seconds(OrionMotion.quick))
        guard !previous.isClosed else { return }
        if retiring === previous {
            retiring = nil
            if shouldKeepWarm(previous) {
                prepared = prepared + [previous]
                return
            }
        }
        let kept = previous === session || previous === incoming || retiring === previous
            || prepared.contains(where: { $0 === previous })
        if !kept { await previous.close() }
    }

    /// Wakes from sleep, or switches element: the new page is shown at once, with the opening hint.
    private func presentNow(_ next: LiveScreenSession, route: ScreenPlayRoute?, pageSize: CGSize?) {
        dropIncoming()
        let previous = session
        let extras = hiddenSessions(except: next)
        prepared = []
        retiring = nil
        pending = nil
        navigationError = nil
        navigating = false
        self.route = route
        self.pageSize = pageSize
        session = next
        Task {
            if let previous, previous !== next { await previous.close() }
            for item in extras where item !== previous && item !== next {
                await item.close()
            }
            guard self.session === next, !next.isClosed else { return }
            await next.open()
            guard self.session === next, !next.isClosed, !next.isFailed else { return }
            self.opened(next)
            self.refreshPrepared()
        }
    }

    private func dropIncoming() {
        guard let dropped = incoming else { return }
        incoming = nil
        pending = nil
        guard dropped !== session, !prepared.contains(where: { $0 === dropped }) else { return }
        Task { await dropped.close() }
    }

    private func makeSession(elementID: String, boardScreenID: String) -> LiveScreenSession {
        LiveScreenSession(
            elementID: elementID, roomID: store.roomID, boardScreenID: boardScreenID,
            boardHTML: store.document.screens.first { $0.id == boardScreenID }?.html,
            versionID: versionID(for: boardScreenID), engine: engine, documents: documents, runtimes: runtimes)
    }

    private func discardFlow() {
        guard let flow = preparingFlow else { return }
        preparingFlow = nil
        Task { await flow.close() }
    }

    private func connect(_ next: LiveScreenSession, element: BoardElement) {
        next.onColdFlow = { [weak self, weak next] targets in
            guard let self, let next, self.session === next || self.incoming === next else { return }
            self.discardFlow()
            let flow = self.makeSession(elementID: next.elementID, boardScreenID: next.boardScreenID)
            self.preparingFlow = flow
            flow.onFailed = { [weak self, weak flow] in
                guard let self, self.preparingFlow === flow else { return }
                self.discardFlow()
                self.refreshPrepared()
            }
            flow.prepareFlow(targets)
        }
        next.onFlowMoved = { [weak self, weak next] id in
            guard let self, let next, self.session === next else { return }
            var path = self.route ?? ScreenPlayRoute(home: next.boardScreenID)
            if self.backTarget == id { path.goBack() } else { path.go(to: id) }
            self.backTarget = nil
            self.route = path
            self.navigationError = nil
            self.pageSize = Self.pageSize(of: id, in: element, screens: self.screens())
        }
        next.onSleep = { [weak self, weak next] in
            guard let self, let next else { return }
            if self.session === next {
                let extras = self.hiddenSessions(except: next)
                self.session = nil
                self.route = nil
                self.pageSize = nil
                self.incoming = nil
                self.pending = nil
                self.retiring = nil
                self.prepared = []
                self.navigationError = nil
                self.navigating = false
                self.discardFlow()
                self.warmedFlow = nil
                Task { for item in extras where item !== next { await item.close() } }
                return
            }
            self.prepared = self.prepared.filter { $0 !== next }
            if self.incoming === next {
                self.incoming = nil
                self.pending = nil
            }
            if self.retiring === next { self.retiring = nil }
        }
        next.onGoto = { [weak self, weak next] key in
            guard let self, let next else { return }
            self.follow(key, from: next)
        }
        next.onPainted = { [weak self, weak next] in
            guard let self, let next else { return }
            self.commitHop(next)
        }
        next.onFailed = { [weak self, weak next] in
            guard let self, let next else { return }
            self.failIncoming(next)
        }
        // The element's own screen, and any design screen a flow card is showing. A page opened on an
        // older version does not get to write that copy over the version Canvas has now.
        let linked = BoardFactory.screenID(fromLink: element.link)
        if next.boardScreenID == linked || next.boardScreenID.hasPrefix("ds-") {
            next.onStill = { [weak self, weak next] html in
                guard let next else { return }
                self?.onStill?(next.boardScreenID, html, next.loadedVersionID)
            }
        }
    }

    /// Closes pages of these screens that loaded another version, and reloads the one on screen
    /// so the engine reads the current version instead of the copy it already has.
    func reopenStalePages(_ boardScreenIDs: [String]) {
        let wanted = Set(boardScreenIDs.map { $0.lowercased() }).subtracting(reopening)
        guard !wanted.isEmpty else { return }
        if let flow = preparingFlow, flow.flowTargets.contains(where: { wanted.contains($0.boardScreenID.lowercased()) }) {
            discardFlow()
        }
        let dropping = prepared.filter { wanted.contains($0.boardScreenID.lowercased()) }
        if !dropping.isEmpty {
            prepared.removeAll { wanted.contains($0.boardScreenID.lowercased()) }
            for page in dropping {
                page.suppressStill()
                page.noteLoadedVersion(nil)
                Task { await page.close() }
            }
        }
        if let incoming, wanted.contains(where: incoming.containsScreen) {
            incoming.suppressStill()
            incoming.noteLoadedVersion(nil)
            dropIncoming()
        }
        guard let session, wanted.contains(where: session.containsScreen) else {
            if !dropping.isEmpty { refreshPrepared() }
            return
        }
        let key = session.boardScreenID.lowercased()
        reopening.insert(key)
        session.suppressStill()
        session.noteLoadedVersion(nil)
        let page = session
        Task { [weak self, weak page] in
            guard let self, let page else { return }
            if page.inFlow, page.usingIt {
                self.backTarget = nil
                page.flowTargets = self.flowMembers(startingAt: page.boardScreenID)
            }
            await page.reload(versionID: self.versionID(for: page.boardScreenID))
            guard self.session === page, !page.isClosed, !page.isFailed else {
                self.reopening.remove(key)
                return
            }
            page.allowStill()
            self.opened(page)
            self.reopening.remove(key)
            self.refreshPrepared()
        }
    }

    private func claimPrepared(_ boardScreenID: String) -> LiveScreenSession? {
        guard let index = prepared.firstIndex(where: {
            $0.boardScreenID == boardScreenID && !$0.isFailed && !$0.isClosed
        }) else { return nil }
        var copy = prepared
        let page = copy.remove(at: index)
        prepared = copy
        if let loaded = page.loadedVersionID, let current = versionID(for: boardScreenID),
           loaded.lowercased() != current.lowercased() {
            page.suppressStill()
            Task { await page.close() }
            return nil
        }
        return page
    }

    private func opened(_ page: LiveScreenSession) {
        if !page.inFlow { page.noteLoadedVersion(versionID(for: page.boardScreenID)) }
    }

    private func versionID(for boardScreenID: String) -> String? {
        let key = boardScreenID.lowercased()
        return screens().first { ScreenPlayRoute.boardScreenID(for: $0) == key }?.versionID
    }

    /// Opens the screens one tap away from the page on screen, and closes any that no longer are.
    private func refreshPrepared() {
        guard let front = session, !front.inFlow, front.usingIt, !front.isFailed, !front.isClosed, front.state == .live else {
            releasePrepared()
            return
        }
        if preparingFlow == nil { prefetchFlow(around: front) }
        let targets = warmIDs(around: front)
        var keep: [LiveScreenSession] = []
        var drop: [LiveScreenSession] = []
        for page in prepared {
            if targets.contains(page.boardScreenID), !page.isFailed, !page.isClosed {
                keep.append(page)
            } else {
                drop.append(page)
            }
        }
        prepared = keep
        var room = Self.preparedLimit - prepared.count
        if let retiring, targets.contains(retiring.boardScreenID), !retiring.isFailed, !retiring.isClosed,
           retiring.state == .live, !prepared.contains(where: { $0.boardScreenID == retiring.boardScreenID }) {
            room -= 1
        }
        let blocked = Set([front.boardScreenID, incoming?.boardScreenID, retiring?.boardScreenID].compactMap { $0 })
        guard let element = store.document.element(id: front.elementID), !element.isDeleted else {
            closeAll(drop)
            return
        }
        for id in targets where room > 0 && !prepared.contains(where: { $0.boardScreenID == id }) && !blocked.contains(id) {
            let page = makeSession(elementID: front.elementID, boardScreenID: id)
            page.usingIt = true
            connect(page, element: element)
            prepared = prepared + [page]
            room -= 1
            Task { await self.finishWarm(page) }
        }
        closeAll(drop)
    }

    private func finishWarm(_ page: LiveScreenSession) async {
        await page.open(urgent: false)
        guard prepared.contains(where: { $0 === page }) else { return }
        if !page.isFailed { opened(page) }
        if page.isFailed || page.isClosed {
            prepared = prepared.filter { $0 !== page }
            await page.close()
        }
    }

    private func shouldKeepWarm(_ page: LiveScreenSession) -> Bool {
        guard let front = session, !front.inFlow, !page.inFlow, front.usingIt, page !== front, page.boardScreenID != front.boardScreenID else { return false }
        guard !page.isFailed, !page.isClosed, page.state == .live else { return false }
        guard warmIDs(around: front).contains(page.boardScreenID) else { return false }
        guard !prepared.contains(where: { $0.boardScreenID == page.boardScreenID }) else { return false }
        return prepared.count < Self.preparedLimit
    }

    /// Board screen ids one tap away: the screen's own links, then `data-meld-action` keys in its page.
    private func warmIDs(around front: LiveScreenSession) -> [String] {
        let list = screens()
        var keys: [String] = []
        if let screen = list.first(where: { ScreenPlayRoute.boardScreenID(for: $0) == front.boardScreenID }) {
            keys.append(contentsOf: screen.links.map(\.targetKey))
        }
        keys.append(contentsOf: ScreenPlayRoute.actionKeys(in: front.document))
        if let html = store.document.screens.first(where: { $0.id == front.boardScreenID })?.html {
            keys.append(contentsOf: ScreenPlayRoute.actionKeys(in: html))
        }
        var ids: [String] = []
        for key in keys {
            guard let target = ScreenPlayRoute.target(forKey: key, among: list) else { continue }
            let id = ScreenPlayRoute.boardScreenID(for: target)
            guard id != front.boardScreenID, !ids.contains(id) else { continue }
            ids.append(id)
            if ids.count == Self.preparedLimit { break }
        }
        return ids
    }

    private func flowMembers(startingAt start: String) -> [LiveWarmTarget] {
        let list = screens()
        guard let flow = FlowHandoff.owningFlow(boardScreenID: start, flows: flows(), screens: list) else { return [] }
        var targets = [LiveWarmTarget(boardScreenID: start, versionID: versionID(for: start))]
        for item in flow.plan.screens {
            guard let screen = ScreenPlayRoute.target(forKey: item.key, among: list) else { continue }
            let id = ScreenPlayRoute.boardScreenID(for: screen)
            guard !targets.contains(where: { $0.boardScreenID == id }) else { continue }
            targets.append(LiveWarmTarget(boardScreenID: id, versionID: screen.versionID))
        }
        return (2...12).contains(targets.count) ? targets : []
    }

    private func prefetchFlow(around front: LiveScreenSession) {
        let targets = Array(flowMembers(startingAt: front.boardScreenID).dropFirst())
        guard !targets.isEmpty else { return }
        let key = targets.map(\.boardScreenID).joined(separator: "\n")
        guard key != warmedFlow else { return }
        warmedFlow = key
        let roomID = store.roomID
        Task { await self.engine.liveWarm(roomID: roomID, targets: targets) }
    }

    private func releasePrepared() {
        warmedFlow = nil
        closeAll(prepared)
        prepared = []
    }

    private func closeAll(_ pages: [LiveScreenSession]) {
        let closing = pages.filter { $0 !== session && $0 !== incoming && $0 !== retiring }
        guard !closing.isEmpty else { return }
        Task { for page in closing { await page.close() } }
    }

    private func hiddenSessions(except shown: LiveScreenSession?) -> [LiveScreenSession] {
        var list: [LiveScreenSession] = []
        func add(_ page: LiveScreenSession?) {
            guard let page, page !== shown, !list.contains(where: { $0 === page }) else { return }
            list.append(page)
        }
        for page in prepared { add(page) }
        add(incoming)
        add(retiring)
        return list
    }

    /// A design screen shown in an element that isn't its own keeps its own size when the shapes differ.
    static func pageSize(of boardScreenID: String, in element: BoardElement, screens: [StreamScreen]) -> CGSize? {
        guard boardScreenID != BoardFactory.screenID(fromLink: element.link),
              let screen = screens.first(where: { ScreenPlayRoute.boardScreenID(for: $0) == boardScreenID }) else { return nil }
        return ScreenPlayRoute.pageSize(content: BoardScreenFrames.size(for: screen.formFactor),
                                        box: BoardGeometry.box(of: element).size)
    }
}
