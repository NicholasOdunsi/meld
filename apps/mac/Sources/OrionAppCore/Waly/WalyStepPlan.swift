import Foundation

/// One step Orion can run. The names match `WalyStepSchema` in the contracts package.
public enum WalyAgentStep: Equatable, Sendable {
    case open(WorkspaceTool)
    case close(WorkspaceTool)
    case focus(target: String, id: String)
    case readDoc(id: String)
    case writeDoc(brief: String, title: String?)
    case editDoc(id: String, brief: String)
    case designFlow(brief: String, title: String?, docIds: [String], reuseKeys: [String], endOn: String?)
    case createScreen(brief: String, title: String?)
    case variations(id: String, brief: String, count: Int)
    case editScreen(id: String, brief: String)
    case makeBoard(brief: String, title: String?)
    case draw(brief: String)
    case editElement(WalyElementEdit)
    case showSite
    case ask(question: String, answers: [String])
    case say(String)

    /// Tools that change the project. Opening a pane, looking or talking is not a change.
    public static let changeTools: Set<String> = [
        "write_doc", "edit_doc", "design_flow", "create_screen", "variations", "edit_screen",
        "make_board", "draw", "edit_element", "show_site",
    ]

    public var tool: String {
        switch self {
        case .open: "open"
        case .close: "close"
        case .focus: "focus"
        case .readDoc: "read_doc"
        case .writeDoc: "write_doc"
        case .editDoc: "edit_doc"
        case .designFlow: "design_flow"
        case .createScreen: "create_screen"
        case .variations: "variations"
        case .editScreen: "edit_screen"
        case .makeBoard: "make_board"
        case .draw: "draw"
        case .editElement: "edit_element"
        case .showSite: "show_site"
        case .ask: "ask"
        case .say: "say"
        }
    }

    /// A long build. It keeps running when Waly is summoned again. Nil for a step that only navigates or talks.
    public var backgroundJob: (tool: String, title: String, targets: [WalyJobTarget])? {
        switch self {
        case .writeDoc(_, let title):
            return (tool: "write_doc", title: Self.jobTitle(title, fallback: "your doc"), targets: [])
        case .editDoc(let id, _):
            return (tool: "edit_doc", title: "that doc", targets: [WalyJobTarget(kind: .doc, id: id)])
        case .createScreen(_, let title):
            return (tool: "create_screen", title: Self.jobTitle(title, fallback: "your screen"), targets: [])
        case .variations(let id, _, _):
            return (tool: "variations", title: "options", targets: [WalyJobTarget(kind: .screen, id: id)])
        case .designFlow(_, let title, let docIds, let reuseKeys, let endOn):
            var targets = docIds.map { WalyJobTarget(kind: .doc, id: $0) }
            targets += reuseKeys.map { WalyJobTarget(kind: .screen, id: $0) }
            if let endOn { targets.append(WalyJobTarget(kind: .screen, id: endOn)) }
            return (tool: "design_flow", title: Self.jobTitle(title, fallback: "your flow"), targets: targets.filter { !$0.id.isEmpty })
        case .editScreen(let id, _):
            return (tool: "edit_screen", title: "that screen", targets: [WalyJobTarget(kind: .screen, id: id)])
        case .makeBoard(_, let title):
            return (tool: "make_board", title: Self.jobTitle(title, fallback: "your board"), targets: [])
        case .draw:
            return (tool: "draw", title: "your drawing", targets: [])
        default:
            return nil
        }
    }

    private static func jobTitle(_ title: String?, fallback: String) -> String {
        guard let title else { return fallback }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}

public struct WalyStepPlan: Equatable, Sendable {
    public var say: String?
    public var steps: [WalyAgentStep]
    public var done: Bool
    /// The planner's own label for the request, such as "answer" or "edit_scoped".
    public var requestType: String?

    public init(say: String?, steps: [WalyAgentStep], done: Bool, requestType: String? = nil) {
        self.say = say
        self.steps = steps
        self.done = done
        self.requestType = requestType
    }

    /// Nil when the value is not a plan the contract would accept.
    public static func parse(_ value: Any?) -> WalyStepPlan? {
        guard let fields = object(value), Set(fields.keys).isSubset(of: ["say", "steps", "done", "requestType"]),
              let done = fields["done"] as? Bool,
              let rawSteps = list(fields["steps"]), rawSteps.count <= 12 else { return nil }
        let requestType = fields["requestType"] as? String
        if let requestType,
           !["edit_scoped", "edit_full", "variations", "create_screen", "create_flow", "document", "answer"].contains(requestType) {
            return nil
        }
        let say: String?
        if fields["say"] is NSNull {
            say = nil
        } else if let text = text(fields["say"], max: 200) {
            say = text
        } else {
            return nil
        }
        var steps: [WalyAgentStep] = []
        for raw in rawSteps {
            guard let step = parseStep(raw) else { return nil }
            steps.append(step)
        }
        return WalyStepPlan(say: say, steps: steps, done: done, requestType: requestType)
    }

    public static func parse(json: String) -> WalyStepPlan? {
        guard let data = json.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return parse(value)
    }

    private static func parseStep(_ value: Any) -> WalyAgentStep? {
        guard let fields = object(value), let tool = fields["tool"] as? String else { return nil }
        switch tool {
        case "open":
            guard keys(fields, ["tool", "pane"]), let pane = pane(fields["pane"]) else { return nil }
            return .open(pane)
        case "close":
            guard keys(fields, ["tool", "pane"]), let pane = pane(fields["pane"]) else { return nil }
            return .close(pane)
        case "focus":
            guard keys(fields, ["tool", "target", "id"]),
                  let target = fields["target"] as? String, ["doc", "screen", "flow"].contains(target),
                  let id = text(fields["id"], max: 200) else { return nil }
            return .focus(target: target, id: id)
        case "read_doc":
            guard keys(fields, ["tool", "id"]), let id = text(fields["id"], max: 200) else { return nil }
            return .readDoc(id: id)
        case "write_doc":
            guard keys(fields, ["tool", "brief", "title"]), let brief = text(fields["brief"], max: 1_000),
                  let title = optional(fields["title"], max: 120) else { return nil }
            return .writeDoc(brief: brief, title: title)
        case "edit_doc":
            guard keys(fields, ["tool", "id", "brief"]), let id = text(fields["id"], max: 200),
                  let brief = text(fields["brief"], max: 1_000) else { return nil }
            return .editDoc(id: id, brief: brief)
        case "design_flow":
            guard keys(fields, ["tool", "brief", "title", "docIds", "reuseKeys", "endOn"]),
                  let brief = text(fields["brief"], max: 1_000),
                  let title = optional(fields["title"], max: 120),
                  let docIds = texts(fields["docIds"], maxCount: 8, maxItem: 200),
                  let reuseKeys = texts(fields["reuseKeys"], maxCount: 12, maxItem: 80),
                  let endOn = optional(fields["endOn"], max: 80) else { return nil }
            return .designFlow(brief: brief, title: title, docIds: docIds, reuseKeys: reuseKeys, endOn: endOn)
        case "create_screen":
            guard keys(fields, ["tool", "brief", "title"]), let brief = text(fields["brief"], max: 1_000),
                  let title = optional(fields["title"], max: 120) else { return nil }
            return .createScreen(brief: brief, title: title)
        case "variations":
            guard keys(fields, ["tool", "id", "brief", "count"]), let id = text(fields["id"], max: 200),
                  let brief = text(fields["brief"], max: 1_000),
                  let count = fields["count"] as? Int, (2...12).contains(count) else { return nil }
            return .variations(id: id, brief: brief, count: count)
        case "edit_screen":
            guard keys(fields, ["tool", "id", "brief"]), let id = text(fields["id"], max: 200),
                  let brief = text(fields["brief"], max: 1_000) else { return nil }
            return .editScreen(id: id, brief: brief)
        case "make_board":
            guard keys(fields, ["tool", "brief", "title"]), let brief = text(fields["brief"], max: 1_000),
                  let title = optional(fields["title"], max: 120) else { return nil }
            return .makeBoard(brief: brief, title: title)
        case "draw":
            guard keys(fields, ["tool", "brief"]), let brief = text(fields["brief"], max: 1_000) else { return nil }
            return .draw(brief: brief)
        case "edit_element":
            guard keys(fields, ["tool", "edit"]), let editFields = object(fields["edit"]),
                  Set(editFields.keys) == ["kind", "value", "snippet", "position"],
                  let edit = WalyElementEdit.parse(editFields) else { return nil }
            return .editElement(edit)
        case "show_site":
            guard keys(fields, ["tool"]) else { return nil }
            return .showSite
        case "ask":
            guard keys(fields, ["tool", "question", "answers"]),
                  let question = text(fields["question"], max: 200),
                  let answers = texts(fields["answers"], maxCount: 3, maxItem: 80) else { return nil }
            return .ask(question: question, answers: answers)
        case "say":
            guard keys(fields, ["tool", "text"]), let text = text(fields["text"], max: 200) else { return nil }
            return .say(text)
        default:
            return nil
        }
    }

    private static func keys(_ fields: [String: Any], _ allowed: Set<String>) -> Bool {
        Set(fields.keys) == allowed
    }

    private static func pane(_ value: Any?) -> WorkspaceTool? {
        guard let name = value as? String, let tool = WorkspaceTool(rawValue: name),
              WorkspaceTool.available.contains(tool) else { return nil }
        return tool
    }

    /// A required string: trimmed, non-empty, and within `max` UTF-16 code units.
    private static func text(_ value: Any?, max: Int) -> String? {
        guard let value, !(value is NSNull), let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf16.count <= max else { return nil }
        return trimmed
    }

    /// A string that may be null. Nil when the value is missing or not a string.
    private static func optional(_ value: Any?, max: Int) -> String?? {
        if value is NSNull { return .some(nil) }
        guard let text = text(value, max: max) else { return nil }
        return .some(text)
    }

    /// JSON objects arrive as NSDictionary, and a null field keeps that cast from succeeding.
    private static func object(_ value: Any?) -> [String: Any]? {
        if let fields = value as? [String: Any] { return fields }
        guard let fields = value as? NSDictionary else { return nil }
        var result: [String: Any] = [:]
        for key in fields.allKeys {
            guard let key = key as? String else { return nil }
            result[key] = fields[key]
        }
        return result
    }

    private static func list(_ value: Any?) -> [Any]? {
        if let rows = value as? [Any] { return rows }
        guard let rows = value as? NSArray else { return nil }
        var items: [Any] = []
        for index in 0..<rows.count { items.append(rows[index]) }
        return items
    }

    private static func texts(_ value: Any?, maxCount: Int, maxItem: Int) -> [String]? {
        guard let rows = list(value), rows.count <= maxCount else { return nil }
        var texts: [String] = []
        for row in rows {
            guard let text = text(row, max: maxItem) else { return nil }
            texts.append(text)
        }
        return texts
    }
}

public struct WalyStepRecord: Equatable, Sendable, Codable {
    public var tool: String
    public var ok: Bool
    public var detail: String
    /// Display name of the screen, doc, flow, or board this step touched.
    public var name: String
    /// Short form of the brief, used when Waly says what changed.
    public var gist: String
    /// Where a click on the result message should go.
    public var focus: WalyResultFocus

    public init(tool: String, ok: Bool, detail: String, name: String = "", gist: String = "",
                focus: WalyResultFocus = .none) {
        self.tool = tool
        self.ok = ok
        self.detail = detail
        self.name = name
        self.gist = gist
        self.focus = focus
    }

    private enum CodingKeys: String, CodingKey {
        case tool, ok, detail, name, gist, focus
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tool = try values.decode(String.self, forKey: .tool)
        ok = try values.decode(Bool.self, forKey: .ok)
        detail = try values.decode(String.self, forKey: .detail)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? ""
        gist = try values.decodeIfPresent(String.self, forKey: .gist) ?? ""
        focus = try values.decodeIfPresent(WalyResultFocus.self, forKey: .focus) ?? .none
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(tool, forKey: .tool)
        try values.encode(ok, forKey: .ok)
        try values.encode(detail, forKey: .detail)
        try values.encode(name, forKey: .name)
        try values.encode(gist, forKey: .gist)
        try values.encode(focus, forKey: .focus)
    }
}

/// The JSON a `waly_step` task sends. History details and the snapshot shrink until it fits.
public enum WalyStepInstruction {
    public static let maxCharacters = 20_000
    /// The most history rows the web app accepts.
    public static let maxHistory = 12

    /// The history that fits. The oldest of what matters least goes first: talk and questions, then
    /// opened panes, looks, the owner's earlier words, and last the work done. The latest row stays.
    public static func sendable(_ history: [WalyStepRecord]) -> [WalyStepRecord] {
        func weight(_ record: WalyStepRecord) -> Int {
            if WalyAgentStep.changeTools.contains(record.tool) { return 4 }
            if WalyAgentLoop.isOwnersWords(record) { return 3 }
            if ["say", "ask"].contains(record.tool) { return 0 }
            return ["open", "close", "focus"].contains(record.tool) ? 1 : 2
        }
        var rows = history
        while rows.count > maxHistory, let index = rows.indices.dropLast().min(by: { weight(rows[$0]) < weight(rows[$1]) }) {
            rows.remove(at: index)
        }
        return rows
    }

    public static func encode(request: String, snapshot: String, history: [WalyStepRecord], check: String? = nil) -> String {
        var snapshot = snapshot
        var history = history
        func payload() -> String {
            var body: [String: Any] = [
                "request": request,
                "snapshot": snapshot,
                "history": history.map { ["tool": $0.tool, "ok": $0.ok, "detail": $0.detail] },
            ]
            if let check, !check.isEmpty { body["check"] = check }
            guard let data = try? JSONSerialization.data(withJSONObject: body),
                  let text = String(data: data, encoding: .utf8) else { return request }
            return text
        }
        var text = payload()
        while text.utf16.count > maxCharacters, !history.isEmpty {
            let longest = history.indices.max { history[$0].detail.utf16.count < history[$1].detail.utf16.count }
            if let longest, history[longest].detail.utf16.count > 200 {
                let next = max(200, history[longest].detail.utf16.count - 500)
                history[longest].detail = capped(history[longest].detail, next)
            } else {
                history.removeFirst()
            }
            text = payload()
        }
        while text.utf16.count > maxCharacters, !snapshot.isEmpty {
            snapshot = capped(snapshot, max(0, snapshot.utf16.count - 500))
            text = payload()
        }
        guard text.utf16.count > maxCharacters else { return text }
        return capped(text, maxCharacters)
    }
}
