import Foundation
import Observation

struct PreviewSource: Codable, Equatable, Sendable { let file: String; let line: Int; let column: Int; var fuzzy: Bool? = nil }

struct PreviewPick: Decodable, Equatable {
    let src: PreviewSource?
    let tag: String
    let text: String
    let html: String
    let computed: [String: String]
    var elementId: Int? = nil
}

enum PreviewMessage: Equatable {
    case picked(PreviewPick)
    case cleared
    case retyped(text: String)
    case resized(width: Int?, height: Int?)

    /// The overlay posts plain JSON objects ({"type": "picked", ...}).
    init?(body: Any) {
        guard let object = body as? [String: Any], let type = object["type"] as? String else { return nil }
        switch type {
        case "picked":
            guard JSONSerialization.isValidJSONObject(object),
                  let data = try? JSONSerialization.data(withJSONObject: object),
                  let pick = try? JSONDecoder().decode(PreviewPick.self, from: data) else { return nil }
            self = .picked(pick)
        case "cleared": self = .cleared
        case "retyped": self = .retyped(text: String((object["text"] as? String ?? "").prefix(2000)))
        case "resized":
            self = .resized(width: object["width"] as? Int, height: object["height"] as? Int)
        default: return nil
        }
    }
}

/// What the web panel sends back (read from window.__orionPreviewEdit.take()).
enum PreviewRequest: Equatable {
    case tweak(field: String, value: String, index: Int?)
    case undo
    case redo
    case describe(String)
    case close
    case remove
    case move(target: PreviewSource, position: String)
    case insert(snippet: String, position: String)
    case classes
    case setClasses([String])
    case tokens
    case setToken(name: String, value: String)
    case pages

    init?(json: [String: Any]) {
        switch json["kind"] as? String {
        case "tweak":
            guard let field = json["field"] as? String, let value = json["value"] as? String else { return nil }
            self = .tweak(field: field, value: value, index: json["index"] as? Int)
        case "undo": self = .undo
        case "redo": self = .redo
        case "describe":
            guard let text = json["text"] as? String else { return nil }
            self = .describe(text)
        case "close": self = .close
        default: return nil
        }
    }
}

@MainActor
@Observable
final class PreviewEditor {
    /// What the web panel renders. Encoded to JSON and pushed into the board.
    struct Selection: Codable, Equatable {
        var starId: String
        var selectionId: String
        var label: String
        var tag: String
        var html: String
        var fields: [String: FieldState]?
        var computed: [String: String]
        var reason: String?
        var locked: String?
        var canUndo: Bool
        var canRedo: Bool
        var pending: Bool

        private enum CodingKeys: String, CodingKey {
            case starId, selectionId, label, tag, html, fields, computed, reason, locked, canUndo, canRedo, pending
        }

        /// The web panel's strict schema wants `fields`, `reason` and `locked` present (null when empty);
        /// synthesized Codable would leave a nil optional out.
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(starId, forKey: .starId)
            try container.encode(selectionId, forKey: .selectionId)
            try container.encode(label, forKey: .label)
            try container.encode(tag, forKey: .tag)
            try container.encode(html, forKey: .html)
            try container.encode(fields, forKey: .fields)
            try container.encode(computed, forKey: .computed)
            try container.encode(reason, forKey: .reason)
            try container.encode(locked, forKey: .locked)
            try container.encode(canUndo, forKey: .canUndo)
            try container.encode(canRedo, forKey: .canRedo)
            try container.encode(pending, forKey: .pending)
        }
    }
    struct FieldState: Codable, Equatable {
        let editable: Bool
        let value: String?
        let runs: [String]?

        private enum CodingKeys: String, CodingKey { case editable, value, runs }

        /// `value` is present-but-nullable on the web side; `runs` is nullish, so it is left out when nil.
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(editable, forKey: .editable)
            try container.encode(value, forKey: .value)
            try container.encodeIfPresent(runs, forKey: .runs)
        }
    }

    private(set) var starID: String?
    private(set) var selection: Selection?
    /// Bumps when the page picks or clears, so Layers can refresh its tree.
    private(set) var pageEvent = 0
    /// Bumps after a helper write, so Layers refreshes without waiting on the page.
    private(set) var writeEvent = 0
    /// The selected element's literal classes, or a reason such as `not-literal` or `no-tailwind`.
    private(set) var classNames: [String] = []
    private(set) var classReason: String?
    /// Brand tokens from the project's CSS. `brandReason` is `no-tokens` when none were found.
    private(set) var brandTokens: [BrandToken] = []
    private(set) var brandReason: String?
    /// Routes the Pages tab can open.
    private(set) var pageList: [ListedPage] = []
    var hasSource: Bool { source != nil }
    var needsBoardExchange: Bool { starID != nil || lastPushed != .some(nil) }

    private let helper: any PreviewEditRunning
    private let root: (String) -> URL?
    private let lockReason: (String) -> String?
    private let send: @MainActor (String, String) async -> Bool
    /// Star id, called before a helper write that is allowed to run. Not used for a refused edit.
    private let beforeWrite: @MainActor (String) async -> Void
    private var source: PreviewSource?
    private var pick: PreviewPick?
    private var selectionID = UUID().uuidString
    private var lastPushed: String??
    @ObservationIgnored private var boardRequestBatch: Task<Void, Never>?
    private var histories: [String: PreviewEditHistory] = [:]
    /// Every helper call (inspect, apply, restore) takes its turn on this one chain, so they never overlap.
    private var writeTail: Task<Void, Never>?
    private var generation = 0
    /// The picked message `source(forPath:)` is waiting on. Finished before the selection update returns.
    private var pathWait: PathWait?
    private var pathTimeout: Task<Void, Never>?

    private struct PathWait {
        let token: UUID
        let continuation: CheckedContinuation<PreviewSource?, Never>
    }

    init(helper: any PreviewEditRunning,
         root: @escaping (String) -> URL?,
         lockReason: @escaping (String) -> String?,
         send: @escaping @MainActor (_ body: String, _ starID: String) async -> Bool,
         beforeWrite: @escaping @MainActor (String) async -> Void = { _ in }) {
        self.helper = helper
        self.root = root
        self.lockReason = lockReason
        self.send = send
        self.beforeWrite = beforeWrite
    }

    func toggle(_ id: String) {
        if starID == id { stop() } else { clearSelection(); starID = id }
    }

    func stop() {
        clearSelection()
        starID = nil
    }

    /// Drops the pick and invalidates every queued or in-flight operation for it.
    private func clearSelection() {
        generation += 1
        selection = nil; source = nil; pick = nil
        selectionID = UUID().uuidString
    }

    /// Runs `work` after everything queued before it. Callers capture what the work needs when they
    /// enqueue, so it never depends on what is selected by the time its turn comes.
    @discardableResult
    private func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = writeTail
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        writeTail = task
        return task
    }

    /// True while `starID` is still the edited Star and nothing was picked, cleared or closed since `generation`.
    private func isCurrent(_ starID: String, _ generation: Int) -> Bool {
        self.starID == starID && self.generation == generation
    }

    func receive(_ message: PreviewMessage) {
        let token = pathWait?.token
        let pickedSource: PreviewSource? = if case .picked(let pick) = message { pick.src } else { nil }
        let finishesPathWait: Bool = if case .picked = message { token != nil } else { false }
        defer {
            if finishesPathWait, let token {
                completePathWait(token, source: pickedSource)
            }
        }
        guard let starID else { return }
        let generation = self.generation
        switch message {
        case .cleared:
            notePage()
            clearSelection()
        case .picked(let next):
            notePage()
            if next.elementId == nil || next.elementId != pick?.elementId {
                clearSelection()
            } else if next == pick {
                return
            } else if next.src != source {
                // The same DOM element survived a recompilation but its source moved.
                // Invalidate operations already queued against the previous location.
                self.generation += 1
            }
            let mine = self.generation
            pick = next; source = next.src
            enqueue { [weak self] in await self?.inspect(next, starID: starID, generation: mine) }
        case .retyped(let text):
            guard let src = source else { return }
            enqueue { [weak self] in
                await self?.performTweak(field: "text", value: text, index: nil, starID: starID, source: src, generation: generation)
            }
        case .resized(let width, let height):
            guard let src = source else { return }
            enqueue { [weak self] in
                if let width {
                    await self?.performTweak(field: "width", value: String(width), index: nil, starID: starID, source: src, generation: generation)
                }
                if let height {
                    await self?.performTweak(field: "height", value: String(height), index: nil, starID: starID, source: src, generation: generation)
                }
            }
        }
    }

    /// Lets tests (and the exchange loop) wait for the work queued so far.
    func settle() async {
        await boardRequestBatch?.value
        await writeTail?.value
    }

    func handle(_ request: PreviewRequest) async {
        guard let starID else { return }
        let generation = self.generation
        switch request {
        case .close: stop()
        case .undo, .redo:
            let undo = request == .undo
            await enqueue { [weak self] in await self?.replay(undo: undo, starID: starID) }.value
        case .describe(let text):
            await enqueue { [weak self] in
                guard let self, self.isCurrent(starID, generation), self.lockReason(starID) == nil else { return }
                await self.describe(text, starID: starID)
            }.value
        case .tweak(let field, let value, let index):
            guard let src = source else { return }
            await enqueue { [weak self] in
                await self?.performTweak(field: field, value: value, index: index, starID: starID, source: src, generation: generation)
            }.value
        case .remove:
            guard let src = source else { return }
            await enqueue { [weak self] in
                await self?.performStructure(.remove, starID: starID, source: src, generation: generation)
            }.value
        case .move(let target, let position):
            guard let src = source else { return }
            await enqueue { [weak self] in
                await self?.performStructure(.move(target, position), starID: starID, source: src, generation: generation)
            }.value
        case .insert(let snippet, let position):
            guard let src = source else { return }
            await enqueue { [weak self] in
                await self?.performStructure(.insert(snippet, position), starID: starID, source: src, generation: generation)
            }.value
        case .classes:
            let src = source
            await enqueue { [weak self] in
                await self?.performClasses(starID: starID, source: src, generation: generation)
            }.value
        case .setClasses(let names):
            guard let src = source else { return }
            await enqueue { [weak self] in
                await self?.performSetClasses(names, starID: starID, source: src, generation: generation)
            }.value
        case .tokens:
            await enqueue { [weak self] in
                await self?.performTokens(starID: starID, generation: generation)
            }.value
        case .setToken(let name, let value):
            await enqueue { [weak self] in
                await self?.performSetToken(name: name, value: value, starID: starID, generation: generation)
            }.value
        case .pages:
            await enqueue { [weak self] in
                await self?.performPages(starID: starID, generation: generation)
            }.value
        }
    }

    /// Selects `path` in the page and returns that element's source. Waits up to 1.5 seconds
    /// (`RESELECT_WAIT_MS`) for the picked message. Nil when the page is missing, the path
    /// cannot be selected, or the message never arrives.
    func source(forPath path: [Int]) async -> PreviewSource? {
        guard let page = PreviewPageRegistry.current else { return nil }
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Only one lookup waits at a time. An earlier one ends with nil instead of waiting forever.
                if let earlier = pathWait { completePathWait(earlier.token, source: nil) }
                pathWait = PathWait(token: token, continuation: continuation)
                pathTimeout?.cancel()
                pathTimeout = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(1500))
                    guard !Task.isCancelled else { return }
                    self?.completePathWait(token, source: nil)
                }
                Task { @MainActor in
                    let selected = await page.selectPath(path)
                    if !selected { self.completePathWait(token, source: nil) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.completePathWait(token, source: nil)
            }
        }
    }

    func snapshotJSON() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let selection, let data = try? encoder.encode(selection) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func resetBoardExchange() { lastPushed = nil }

    /// Synchronize with the current board mount. Each request is bound to the pick the panel displayed.
    func exchange(_ evaluate: (_ script: String, _ arguments: [String: Any]) async -> Any?) async {
        if let starID, let current = selection {
            let reason = lockReason(starID)
            if current.locked != reason { selection?.locked = reason }
        }
        let json = snapshotJSON()
        if lastPushed != .some(json) {
            let sent = await evaluate(
                """
                const bridge = window.__orionPreviewEdit;
                if (!bridge) return false;
                bridge.setSelection(json);
                return true;
                """,
                ["json": json.map { $0 as Any } ?? NSNull()]
            )
            guard !Task.isCancelled, sent as? Bool == true else { return }
            lastPushed = .some(json)
        }
        // Keep polling while a request is running so the board can display its pending state.
        guard boardRequestBatch == nil else { return }
        guard let requests = await evaluate("return window.__orionPreviewEdit?.take()", [:]) as? [[String: Any]] else {
            lastPushed = nil
            return
        }
        guard !Task.isCancelled, !requests.isEmpty else { return }
        boardRequestBatch = Task { [weak self] in
            guard let self else { return }
            defer { self.boardRequestBatch = nil }
            for object in requests {
                if let selection = self.selection, object["selectionId"] as? String == selection.selectionId,
                   let request = PreviewRequest(json: object) {
                    await self.handle(request)
                }
            }
        }
    }

    // MARK: Helper calls

    /// Nil when the helper failed, said nothing, or said something that is not a JSON object.
    private func call(_ object: [String: Any]) async -> [String: Any]? {
        guard JSONSerialization.isValidJSONObject(object),
              let request = try? JSONSerialization.data(withJSONObject: object),
              let data = await helper.run(request), !data.isEmpty else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func isOK(_ reply: [String: Any]?) -> Bool {
        reply?["ok"] as? Bool == true
    }

    private func srcJSON(_ source: PreviewSource) -> [String: Any] {
        var json: [String: Any] = ["file": source.file, "line": source.line, "column": source.column]
        if let fuzzy = source.fuzzy { json["fuzzy"] = fuzzy }
        return json
    }

    private func fields(from reply: [String: Any]) -> [String: FieldState]? {
        guard let object = reply["fields"], JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let fields = try? JSONDecoder().decode([String: FieldState].self, from: data) else { return nil }
        return fields.mapValues { field in
            // Keep the rest of the inspector available for a literal too large for an input.
            guard (field.value?.utf16.count ?? 0) <= 2_000, (field.runs?.count ?? 0) <= 8,
                  field.runs?.allSatisfy({ $0.utf16.count <= 2_000 }) ?? true else {
                return FieldState(editable: false, value: nil, runs: nil)
            }
            return field
        }
    }

    private func changes(from reply: [String: Any]) -> [PreviewEditChange]? {
        guard let raw = reply["changes"], JSONSerialization.isValidJSONObject(raw),
              let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
        return try? JSONDecoder().decode([PreviewEditChange].self, from: data)
    }

    private func reasonText(_ reply: [String: Any]?) -> String {
        switch reply?["reason"] as? String {
        case "conflict": "The file changed since. Pick the element again."
        case "too-large": "This file is too large to edit directly. Describe the change instead."
        case "not-literal": "This value comes from code, so Orion can't change it directly. Describe the change instead."
        default: "Orion can't find this element's code. Describe the change instead."
        }
    }

    private func publish(fields: [String: FieldState]?, reason: String?, starID: String, pending: Bool = false) {
        guard let pick else { return }
        let history = histories[starID] ?? PreviewEditHistory()
        selection = Selection(starId: starID, selectionId: selectionID, label: pick.tag, tag: pick.tag, html: pick.html, fields: fields,
                              computed: pick.computed, reason: reason, locked: lockReason(starID),
                              canUndo: history.canUndo, canRedo: history.canRedo, pending: pending)
    }

    private func inspect(_ pick: PreviewPick, starID: String, generation: Int) async {
        guard isCurrent(starID, generation) else { return }
        guard let src = pick.src, let root = root(starID) else {
            publish(fields: nil, reason: reasonText(nil), starID: starID); return
        }
        let reply = await call(["op": "inspect", "root": root.path, "src": srcJSON(src)])
        guard isCurrent(starID, generation) else { return }
        if let reply, isOK(reply), let fields = fields(from: reply) {
            publish(fields: fields, reason: nil, starID: starID)
        } else {
            publish(fields: nil, reason: reasonText(reply), starID: starID)
        }
    }

    /// Drops line-level undo for one Star. A checkpoint restore puts the files somewhere those edits no longer match.
    func clearHistory(for starID: String) {
        histories.removeValue(forKey: starID)
        guard self.starID == starID, selection != nil else { return }
        publish(fields: selection?.fields, reason: selection?.reason, starID: starID)
    }

    /// The worktree for a helper write that is allowed to run. A refused edit does not call `beforeWrite`.
    private func beginWrite(starID: String, generation: Int) async -> URL? {
        guard isCurrent(starID, generation) else { return nil }
        if lockReason(starID) != nil {
            publish(fields: selection?.fields, reason: selection?.reason, starID: starID)
            return nil
        }
        guard root(starID) != nil else { return nil }
        await beforeWrite(starID)
        guard isCurrent(starID, generation) else { return nil }
        if lockReason(starID) != nil {
            publish(fields: selection?.fields, reason: selection?.reason, starID: starID)
            return nil
        }
        return root(starID)
    }

    /// One queued edit. `source`, `starID` and `generation` are what was selected when the edit was requested;
    /// if the selection moved on before this turn, the edit is dropped without touching the helper.
    private func performTweak(field: String, value: String, index: Int?, starID: String,
                              source: PreviewSource, generation: Int) async {
        guard let root = await beginWrite(starID: starID, generation: generation) else { return }
        publish(fields: selection?.fields, reason: nil, starID: starID, pending: true)
        var tweak: [String: Any] = ["field": field, "value": value]
        if let index { tweak["index"] = index }
        let reply = await call(["op": "apply", "root": root.path, "src": srcJSON(source), "tweak": tweak])
        guard let reply, isOK(reply) else {
            if isCurrent(starID, generation) {
                publish(fields: selection?.fields, reason: reasonText(reply), starID: starID)
            }
            return
        }
        // The file changed on disk, so the edit is recorded even if the selection has moved on
        // or the refreshed fields are unreadable.
        if let changes = changes(from: reply) {
            histories[starID, default: PreviewEditHistory()].record(changes)
        }
        noteWrite()
        guard isCurrent(starID, generation) else { return }
        publish(fields: fields(from: reply) ?? selection?.fields, reason: nil, starID: starID)
    }

    private enum StructureChange {
        case remove
        case move(PreviewSource, String)
        case insert(String, String)

        var op: String {
            switch self {
            case .remove: "remove"
            case .move: "move"
            case .insert: "insert"
            }
        }

        var isMove: Bool {
            if case .move = self { return true }
            return false
        }
    }

    /// One queued structural edit. `source` is the element that was selected when the edit was requested.
    private func performStructure(_ change: StructureChange, starID: String, source: PreviewSource, generation: Int) async {
        guard let root = await beginWrite(starID: starID, generation: generation) else { return }
        publish(fields: selection?.fields, reason: nil, starID: starID, pending: true)
        var object: [String: Any] = ["op": change.op, "root": root.path, "src": srcJSON(source)]
        switch change {
        case .remove:
            break
        case .move(let target, let position):
            object["target"] = srcJSON(target)
            object["position"] = position
        case .insert(let snippet, let position):
            object["snippet"] = snippet
            object["position"] = position
        }
        let reply = await call(object)
        guard let reply, isOK(reply) else {
            if isCurrent(starID, generation) {
                let reason = change.isMove ? moveRefusal(reply) : reasonText(reply)
                publish(fields: selection?.fields, reason: reason, starID: starID)
            }
            return
        }
        if let changes = changes(from: reply) {
            histories[starID, default: PreviewEditHistory()].record(changes)
        }
        noteWrite()
        guard isCurrent(starID, generation) else { return }
        publish(fields: selection?.fields, reason: nil, starID: starID)
        await PreviewPageRegistry.current?.reselect()
    }

    private func moveRefusal(_ reply: [String: Any]?) -> String {
        switch reply?["reason"] as? String {
        case "not-literal": "That part is built by code, so it can't be moved here."
        case "other-file": "It lives in another file, so it can't move there yet."
        default: reasonText(reply)
        }
    }

    private func performClasses(starID: String, source: PreviewSource?, generation: Int) async {
        guard isCurrent(starID, generation), let root = root(starID) else { return }
        let tailwind = usesTailwind(root)
        let reply: [String: Any]?
        if let source {
            reply = await call(["op": "classes", "root": root.path, "src": srcJSON(source)])
        } else {
            reply = nil
        }
        guard isCurrent(starID, generation) else { return }
        if !tailwind || reply?["reason"] as? String == "no-tailwind" {
            classNames = []
            classReason = "no-tailwind"
            return
        }
        if let reply, isOK(reply), let names = stringList(reply["classes"]) {
            classNames = names
            classReason = nil
            return
        }
        classNames = []
        classReason = reply?["reason"] as? String
    }

    private func performSetClasses(_ names: [String], starID: String, source: PreviewSource, generation: Int) async {
        guard let root = await beginWrite(starID: starID, generation: generation) else { return }
        publish(fields: selection?.fields, reason: nil, starID: starID, pending: true)
        let reply = await call(["op": "setClasses", "root": root.path, "src": srcJSON(source), "classes": names])
        if reply?["reason"] as? String == "not-literal" {
            guard isCurrent(starID, generation) else { return }
            classNames = []
            classReason = "not-literal"
            publish(fields: selection?.fields, reason: nil, starID: starID)
            return
        }
        let wrote = await commitEdit(reply, starID: starID, generation: generation, reselect: true)
        guard wrote, isCurrent(starID, generation), classReason != "no-tailwind" else { return }
        classNames = names
        classReason = nil
    }

    private func performTokens(starID: String, generation: Int) async {
        guard isCurrent(starID, generation), let root = root(starID) else { return }
        let reply = await call(["op": "tokens", "root": root.path])
        guard isCurrent(starID, generation) else { return }
        guard let reply, isOK(reply) else {
            brandTokens = []
            brandReason = reply?["reason"] as? String ?? "no-tokens"
            return
        }
        brandTokens = objectList(reply["tokens"]).compactMap { item in
            guard let name = item["name"] as? String, let value = item["value"] as? String,
                  let kind = item["kind"] as? String, let file = item["file"] as? String else { return nil }
            return BrandToken(name: name, value: value, kind: kind, file: file)
        }
        brandReason = brandTokens.isEmpty ? "no-tokens" : nil
    }

    private func performSetToken(name: String, value: String, starID: String, generation: Int) async {
        guard let root = await beginWrite(starID: starID, generation: generation) else { return }
        publish(fields: selection?.fields, reason: nil, starID: starID, pending: true)
        let reply = await call(["op": "setToken", "root": root.path, "name": name, "value": value])
        let wrote = await commitEdit(reply, starID: starID, generation: generation, reselect: false)
        guard wrote, isCurrent(starID, generation) else { return }
        if let index = brandTokens.firstIndex(where: { $0.property == name }) {
            brandTokens[index].value = value
        }
    }

    private func performPages(starID: String, generation: Int) async {
        guard isCurrent(starID, generation), let root = root(starID) else { return }
        let reply = await call(["op": "pages", "root": root.path])
        guard isCurrent(starID, generation) else { return }
        guard let reply, isOK(reply) else {
            pageList = []
            return
        }
        pageList = objectList(reply["pages"]).compactMap { item in
            guard let route = item["route"] as? String, let file = item["file"] as? String else { return nil }
            return ListedPage(route: route, file: file)
        }
    }

    /// Records a successful write the way a move or remove does. Returns false when the helper refused.
    private func commitEdit(_ reply: [String: Any]?, starID: String, generation: Int, reselect: Bool) async -> Bool {
        guard let reply, isOK(reply) else {
            if isCurrent(starID, generation) {
                publish(fields: selection?.fields, reason: reasonText(reply), starID: starID)
            }
            return false
        }
        if let changes = changes(from: reply) {
            histories[starID, default: PreviewEditHistory()].record(changes)
        }
        noteWrite()
        guard isCurrent(starID, generation) else { return true }
        publish(fields: selection?.fields, reason: nil, starID: starID)
        if reselect { await PreviewPageRegistry.current?.reselect() }
        return true
    }

    /// Same dependency check the helper uses before it will edit Tailwind classes.
    private func usesTailwind(_ root: URL) -> Bool {
        guard let data = try? Data(contentsOf: root.appending(path: "package.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        for field in ["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"] {
            if let deps = manifest[field] as? [String: Any], deps["tailwindcss"] != nil { return true }
        }
        return false
    }

    private func stringList(_ value: Any?) -> [String]? {
        if let names = value as? [String] { return names }
        if let names = value as? [Any] {
            let strings = names.compactMap { $0 as? String }
            return strings.count == names.count ? strings : nil
        }
        return nil
    }

    private func objectList(_ value: Any?) -> [[String: Any]] {
        if let rows = value as? [[String: Any]] { return rows }
        if let rows = value as? [Any] { return rows.compactMap { $0 as? [String: Any] } }
        return []
    }

    private func notePage() { pageEvent &+= 1 }
    private func noteWrite() { writeEvent &+= 1 }

    private func completePathWait(_ token: UUID, source: PreviewSource?) {
        guard pathWait?.token == token else { return }
        let continuation = pathWait?.continuation
        pathWait = nil
        pathTimeout?.cancel()
        pathTimeout = nil
        continuation?.resume(returning: source)
    }

    /// Undo/redo act on the Star's history, not on one element, so they only need the Star to still be edited.
    private func replay(undo: Bool, starID: String) async {
        guard self.starID == starID, lockReason(starID) == nil, let root = root(starID) else { return }
        let history = histories[starID] ?? PreviewEditHistory()
        guard let changes = undo ? history.nextUndo() : history.nextRedo() else { return }
        publish(fields: selection?.fields, reason: nil, starID: starID, pending: true)
        let files = changes.map { change in
            ["path": change.path, "expect": undo ? change.after : change.before, "contents": undo ? change.before : change.after]
        }
        let reply = await call(["op": "restore", "root": root.path, "files": files])
        guard isOK(reply) else {
            if self.starID == starID { publish(fields: selection?.fields, reason: reasonText(reply), starID: starID) }
            return
        }
        // Writes are serialised, so the stacks are as we read them; mutate in place after the await.
        if undo { histories[starID, default: PreviewEditHistory()].didUndo() }
        else { histories[starID, default: PreviewEditHistory()].didRedo() }
        noteWrite()
        if self.starID == starID, let pick {
            await inspect(pick, starID: starID, generation: generation)
        }
    }

    private func describe(_ text: String, starID: String) async {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty, let pick else { return }
        var lines = ["Change this element in the app:"]
        if let src = source, let directory = root(starID) {
            let base = directory.resolvingSymlinksInPath().standardizedFileURL.path + "/"
            let file = src.file.hasPrefix("/") ? URL(fileURLWithPath: src.file) : directory.appending(path: src.file)
            let path = file.resolvingSymlinksInPath().standardizedFileURL.path
            if path.hasPrefix(base) {
                lines.append("Code: \(path.dropFirst(base.count)):\(src.line)")
            }
        }
        lines.append("Element: \(pick.html)")
        let styles = pick.computed.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        if !styles.isEmpty { lines.append("Styles: \(styles)") }
        lines.append("Request: \(request)")
        let generation = self.generation
        publish(fields: selection?.fields, reason: nil, starID: starID, pending: true)
        if await send(String(lines.joined(separator: "\n").prefix(10_000)), starID),
           isCurrent(starID, generation) {
            stop()
        } else if isCurrent(starID, generation) {
            publish(fields: selection?.fields, reason: "Orion couldn't send this build request.", starID: starID)
        }
    }
}
