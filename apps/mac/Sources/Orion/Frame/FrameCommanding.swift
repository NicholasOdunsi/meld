import OrionAppCore

/// The page side of the native frame: run a frame command in the Orion page,
/// or load a page directly when no page is there to ask.
@MainActor
protocol FrameCommanding: AnyObject {
    func callFrame(_ functionBody: String, arguments: [String: any Sendable]) async -> FrameCallResult
    func callStarRoute(_ functionBody: String, arguments: [String: any Sendable]) async -> StarRouteChoice
    func callWalyAction(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyActionChoice
    func callWalyStep(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyStepPlan?
    func callWalyDesign(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDesignStatus
    func callWalyDesignFlow(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDesignFlowStatus
    func callWalyDoc(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDocStatus
    func callWalyDrawing(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDrawingStatus
    /// Runs page code that answers with a string (used for JSON the app decodes itself).
    func callString(_ functionBody: String, arguments: [String: any Sendable]) async -> String?
    func load(path: String)
}

enum WalyActionChoice {
    case siteToCanvas, ask, fallback
    case createScreen(title: String?, confirm: Bool)
    case createFlow(title: String?, confirm: Bool)
    case variations(title: String?, count: Int, confirm: Bool)
    /// One visual to look at on Canvas. `brief` is what the chooser says the board should show.
    case board(title: String?, brief: String, confirm: Bool)
    case editScreen(confirm: Bool)
    case editElement(WalyElementEdit, confirm: Bool)
    case document(edit: Bool, confirm: Bool)
    case draw(confirm: Bool)

    /// Choices that build Canvas screens or a flow.
    var buildsScreens: Bool {
        switch self {
        case .createScreen, .createFlow, .variations: return true
        default: return false
        }
    }

    static func parse(_ value: Any?) -> Self {
        switch value as? String {
        case "site_to_canvas": return .siteToCanvas
        case "ask": return .ask
        default: break
        }
        guard let fields = value as? [String: Any], let confidence = fields["confidence"] as? Double else { return .fallback }
        switch fields["action"] as? String {
        case "create_screen": return .createScreen(title: fields["title"] as? String, confirm: confidence < 0.7)
        case "create_flow": return .createFlow(title: fields["title"] as? String, confirm: confidence < 0.7)
        case "variations":
            let count = (fields["variationCount"] as? Int) ?? (fields["variationCount"] as? Double).map(Int.init) ?? 3
            guard (2...12).contains(count) else { return .fallback }
            return .variations(title: fields["title"] as? String, count: count, confirm: confidence < 0.7)
        case "board":
            // Keep in step with the brief max on WalyActionResultSchema.
            guard let brief = (fields["brief"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !brief.isEmpty, brief.utf16.count <= 1_000 else { return .fallback }
            return .board(title: fields["title"] as? String, brief: brief, confirm: confidence < 0.7)
        case "edit_screen": return .editScreen(confirm: confidence < 0.7)
        case "edit_element":
            guard let editFields = fields["edit"] as? [String: Any], let edit = WalyElementEdit.parse(editFields) else { return .fallback }
            return .editElement(edit, confirm: confidence < 0.7)
        case "write_doc": return .document(edit: false, confirm: confidence < 0.7)
        case "edit_doc": return .document(edit: true, confirm: confidence < 0.7)
        case "draw": return .draw(confirm: confidence < 0.7)
        default: return .fallback
        }
    }
}

enum WalyDesignStatus: Equatable {
    case queued(String), pending, ready(screenID: String, promoted: Bool, versionID: String?), failed(String)

    static func parse(_ value: Any?) -> Self {
        let failure = Self.failed("Waly couldn’t reach the screen generator. Try again.")
        guard let fields = value as? [String: Any] else { return failure }
        switch fields["status"] as? String {
        case "queued":
            return (fields["taskId"] as? String).map(Self.queued) ?? failure
        case "pending": return .pending
        case "ready":
            guard let id = fields["screenId"] as? String, let promoted = fields["promoted"] as? Bool else { return failure }
            let version = (fields["versionId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .ready(screenID: id, promoted: promoted, versionID: version)
        case "error": return (fields["message"] as? String).map(Self.failed) ?? failure
        default: return failure
        }
    }
}

/// Where a planned flow is: planning, building its screens, or on Canvas.
enum WalyDesignFlowStatus: Equatable {
    case queued(flowID: String, taskID: String)
    case planning
    case building(name: String, ready: Int, total: Int)
    /// The new screens exist; Waly is adding a button to a screen another flow already owns.
    case addingButton(name: String, ready: Int, total: Int, detail: String)
    case ready(flowID: String, name: String, screenIDs: [String], total: Int)
    case failed(String)

    static func parse(_ value: Any?) -> Self {
        let failure = Self.failed("Waly couldn’t reach the flow planner. Try again.")
        guard let fields = value as? [String: Any] else { return failure }
        switch fields["status"] as? String {
        case "queued":
            guard let flowID = fields["flowId"] as? String, let taskID = fields["taskId"] as? String else { return failure }
            return .queued(flowID: flowID, taskID: taskID)
        case "planning":
            return .planning
        case "building":
            guard let ready = fields["ready"] as? Int, let total = fields["total"] as? Int,
                  total > 0, (0...total).contains(ready) else { return failure }
            let name = fields["name"] as? String ?? ""
            if let detail = fields["detail"] as? String, !detail.isEmpty {
                return .addingButton(name: name, ready: ready, total: total, detail: detail)
            }
            return .building(name: name, ready: ready, total: total)
        case "ready":
            guard let flowID = fields["flowId"] as? String else { return failure }
            let screenIDs = fields["screenIds"] as? [String] ?? []
            return .ready(flowID: flowID, name: fields["name"] as? String ?? "",
                          screenIDs: screenIDs, total: fields["total"] as? Int ?? screenIDs.count)
        case "error":
            return (fields["message"] as? String).map(Self.failed) ?? failure
        default:
            return failure
        }
    }
}

enum WalyDocStatus: Equatable {
    case queued(String), pending, ready(WorkspaceDoc), failed(String)

    static func parse(_ value: Any?) -> Self {
        let failure = Self.failed("Waly couldn’t reach the document writer. Try again.")
        guard let fields = value as? [String: Any] else { return failure }
        switch fields["status"] as? String {
        case "queued": return (fields["taskId"] as? String).map(Self.queued) ?? failure
        case "pending": return .pending
        case "ready":
            guard let doc = fields["document"] as? [String: String],
                  let title = doc["title"], (1...120).contains(title.utf16.count),
                  let markdown = doc["markdown"], markdown.utf16.count <= 30_000 else { return failure }
            let html = doc["html"]
            if let html, !(1...30_000).contains(html.utf16.count) { return failure }
            return .ready(.init(title: title, body: markdown, html: html))
        case "error": return (fields["message"] as? String).map(Self.failed) ?? failure
        default: return failure
        }
    }
}

enum WalyDrawingStatus: Equatable {
    case queued(String), pending, unavailable, saved, failed(String)

    static func parse(_ value: Any?) -> Self {
        let failure = Self.failed("Waly couldn’t reach Canvas. Try again.")
        guard let fields = value as? [String: Any] else { return .unavailable }
        switch fields["status"] as? String {
        case "queued": return (fields["taskId"] as? String).map(Self.queued) ?? failure
        case "pending": return .pending
        case "saved": return .saved
        case "error": return (fields["message"] as? String).map(Self.failed) ?? failure
        default: return failure
        }
    }
}

extension FrameCommanding {
    func callWalyAction(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyActionChoice { .fallback }
    func callWalyStep(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyStepPlan? { nil }
    func callWalyDesign(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDesignStatus { .parse(nil) }
    func callWalyDesignFlow(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDesignFlowStatus { .parse(nil) }
    func callWalyDoc(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDocStatus { .parse(nil) }
    func callWalyDrawing(_ functionBody: String, arguments: [String: any Sendable]) async -> WalyDrawingStatus { .parse(nil) }
    func callString(_ functionBody: String, arguments: [String: any Sendable]) async -> String? { nil }
}
