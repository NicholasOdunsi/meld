import Foundation

/// Where a click on Waly's result message should land.
public enum WalyResultFocus: Equatable, Sendable, Codable {
    case none
    case screen(String)
    case doc(String)
    case flow(String)
    case canvas
    case docs
}

/// What one step reported back, plus the name and gist the result message needs.
public struct WalyStepNote: Equatable, Sendable, ExpressibleByStringInterpolation {
    public var detail: String
    public var name: String
    public var gist: String
    public var focus: WalyResultFocus

    public init(_ detail: String, name: String = "", gist: String = "", focus: WalyResultFocus = .none) {
        self.detail = detail
        self.name = name
        self.gist = gist
        self.focus = focus
    }

    public init(stringLiteral value: String) {
        self.init(value)
    }

    public init(stringInterpolation: DefaultStringInterpolation) {
        self.init(String(stringInterpolation: stringInterpolation))
    }
}

/// The line Waly shows when a request finishes, and where a click on it goes.
public struct WalyResultMessage: Equatable, Sendable {
    public var text: String
    public var focus: WalyResultFocus

    public init(text: String, focus: WalyResultFocus) {
        self.text = text
        self.focus = focus
    }
}

/// Builds the end-of-request line from the step history: the tool, the target's name, and the brief's gist.
public enum WalyResultSummary {
    /// How long the result stays. A pointer resting on it holds it open.
    public static let lifetime: Duration = .seconds(6)

    /// The one thing `show_site` can report besides success.
    public static let siteNotRunning = "The site isn't running yet."

    /// `edit_element` can't do every change. The owner sees the first line; the planner reads both.
    public static let elementNeedsScreen = "That can't be changed directly.\nIf it is in a design screen, use edit_screen on that screen instead."

    /// Fills in the name, gist, and focus the step already knows. A note's own values win.
    /// A finished step with no detail of its own gets its outcome, which the next plan reads.
    public static func record(step: WalyAgentStep, ok: Bool, note: WalyStepNote) -> WalyStepRecord {
        let known = describe(step)
        var name = filled(note.name) ?? known.name
        if case .variations(_, _, let count) = step { name = "\(count) options for \(name)" }
        var record = WalyStepRecord(
            tool: step.tool,
            ok: ok,
            detail: note.detail,
            name: name,
            gist: filled(note.gist) ?? known.gist,
            focus: note.focus == .none ? known.focus : note.focus
        )
        if ok, filled(record.detail) == nil { record.detail = line(record) ?? "Done" }
        return record
    }

    /// Nil when the history has nothing to tell the owner (a look, a question, or no steps).
    /// An answer or a "can't do that" said beside the work stays on this line, so it is still readable.
    public static func message(for history: [WalyStepRecord]) -> WalyResultMessage? {
        let pieces = pieces(in: history)
        guard !pieces.isEmpty else { return nil }
        let kept = fit(pieces)
        var text = kept.map(\.text).joined(separator: ". ")
        let answers = history.compactMap { record -> String? in
            guard record.ok, record.tool == "say" else { return nil }
            return filled(record.detail)
        }
        var seen: Set<String> = []
        for answer in answers where seen.insert(answer).inserted {
            if !text.contains(answer) { text += ". \(answer)" }
        }
        let focus = kept.last { $0.focus != .none }?.focus ?? .none
        return WalyResultMessage(text: text, focus: focus)
    }

    public static func containsFailure(_ history: [WalyStepRecord]) -> Bool {
        history.contains { !$0.ok }
    }

    private struct Piece {
        var text: String
        var failed: Bool
        var focus: WalyResultFocus
        var tool: String = ""
        var name: String = ""
        var gist: String = ""
    }

    private static let navigationTools: Set<String> = ["open", "close", "focus"]

    private static func pieces(in history: [WalyStepRecord]) -> [Piece] {
        let hasChange = history.contains { !$0.ok || WalyAgentStep.changeTools.contains($0.tool) }
        var pieces: [Piece] = []
        for (index, record) in history.enumerated() {
            if record.ok, hasChange, navigationTools.contains(record.tool) { continue }
            // A later try of the same change worked, so the failure is no longer true.
            if !record.ok, history.dropFirst(index + 1).contains(where: {
                $0.ok && $0.tool == record.tool && $0.name.lowercased() == record.name.lowercased()
                    && $0.gist.lowercased() == record.gist.lowercased()
            }) { continue }
            // The same failure is said once, with the last reason.
            if !record.ok, let earlier = pieces.lastIndex(where: {
                $0.failed && $0.tool == record.tool && $0.name.lowercased() == record.name.lowercased()
                    && $0.gist.lowercased() == record.gist.lowercased()
            }) {
                if let text = line(record) {
                    pieces[earlier] = Piece(text: text, failed: true, focus: record.focus,
                                            tool: record.tool, name: record.name, gist: record.gist)
                }
                continue
            }
            // The planner made the change on the screen instead, so nothing is left undone.
            if record.tool == "edit_element", record.detail == elementNeedsScreen,
               history.contains(where: { $0.ok && $0.tool == "edit_screen" }) { continue }
            guard let text = line(record) else { continue }
            pieces.append(Piece(text: text, failed: !record.ok, focus: record.focus,
                                tool: record.tool, name: record.name, gist: record.gist))
        }
        return pieces
    }

    /// Screens changed or added are counted rather than listed, so none of them goes unmentioned.
    private static func counted(_ pieces: [Piece]) -> [Piece] {
        var pieces = pieces
        for (tool, verb, rest) in [("edit_screen", "Updated", "screens"), ("create_screen", "Added", "screens to Canvas")] {
            func same(_ piece: Piece) -> Bool { !piece.failed && piece.tool == tool }
            let group = pieces.filter(same)
            let names = Set(group.map { $0.name.lowercased() })
            guard names.count > 1, let first = pieces.firstIndex(where: same), let focus = group.last?.focus else { continue }
            pieces.removeAll(where: same)
            pieces.insert(Piece(text: "\(verb) \(names.count) \(rest)", failed: false, focus: focus), at: first)
        }
        return pieces
    }

    /// Failures stay. Screens are counted, then older successes drop, once the line would be too long to read.
    private static func fit(_ pieces: [Piece]) -> [Piece] {
        var kept = pieces
        func length() -> Int { kept.map(\.text).joined(separator: ". ").count }
        if length() > 220 { kept = counted(kept) }
        while length() > 220, kept.count > 1 {
            guard let index = kept.firstIndex(where: { !$0.failed }) else { break }
            kept.remove(at: index)
        }
        if length() > 220, let last = kept.last {
            return [Piece(text: shorten(last.text, 220), failed: last.failed, focus: last.focus)]
        }
        return kept
    }

    private static func line(_ record: WalyStepRecord) -> String? {
        if !record.ok { return failure(record) }
        let name = objectName(record.tool, name: record.name)
        switch record.tool {
        case "edit_screen", "edit_doc", "edit_element":
            guard let gist = filled(record.gist) else { return "Updated \(name)" }
            return "Updated \(name): \(gist)"
        case "write_doc":
            return "Added \(name) to Docs"
        case "show_site" where record.detail == siteNotRunning:
            return "The site isn't running yet"
        case "make_board", "design_flow", "draw", "show_site", "create_screen", "variations":
            return "Added \(name) to Canvas"
        case "open", "focus":
            return "Opened \(name)"
        case "close":
            return "Closed \(name)"
        default:
            return nil
        }
    }

    private static func failure(_ record: WalyStepRecord) -> String {
        let verb = failureVerb(record.tool)
        let name = filled(record.name) ?? ""
        let reason = reason(record.detail)
        let gist = filled(record.gist)
        let target = [filled(name), gist].compactMap { $0 }.joined(separator: ", ")
        if reason.isEmpty {
            return target.isEmpty ? "Couldn't \(verb)" : "Couldn't \(verb) \(target)"
        }
        if target.isEmpty { return "Couldn't \(verb): \(reason)" }
        return "Couldn't \(verb) \(target): \(reason)"
    }

    private static func failureVerb(_ tool: String) -> String {
        switch tool {
        case "edit_screen", "edit_doc", "edit_element": "update"
        case "write_doc", "make_board", "design_flow", "draw", "create_screen", "variations": "add"
        case "show_site": "show"
        case "open", "focus": "open"
        case "close": "close"
        case "read_doc": "read"
        default: "finish"
        }
    }

    private static func objectName(_ tool: String, name: String) -> String {
        if let name = filled(name) { return name }
        switch tool {
        case "edit_screen": return "the screen"
        case "edit_doc": return "the doc"
        case "edit_element": return "the circled element"
        case "write_doc": return "a doc"
        case "make_board": return "a board"
        case "create_screen": return "a screen"
        case "variations": return "options"
        case "design_flow": return "a flow"
        case "draw": return "your drawing"
        case "show_site": return "the site"
        default: return "that"
        }
    }

    private static func describe(_ step: WalyAgentStep) -> (name: String, gist: String, focus: WalyResultFocus) {
        switch step {
        case .open(let tool):
            return (tool.title, "", paneFocus(tool))
        case .close(let tool):
            return (tool.title, "", .none)
        case .focus(let target, let id):
            return (id, "", targetFocus(target, id: id))
        case .readDoc(let id):
            return (id, "", .doc(id))
        case .writeDoc(let brief, let title):
            return (clean(title), gist(brief), .docs)
        case .editDoc(let id, let brief):
            return (id, gist(brief), .doc(id))
        case .designFlow(let brief, let title, _, _, _):
            return (clean(title), gist(brief), .canvas)
        case .createScreen(let brief, let title):
            return (clean(title), gist(brief), .canvas)
        case .variations(let id, let brief, _):
            return (id, gist(brief), .screen(id))
        case .editScreen(let id, let brief):
            return (id, gist(brief), .screen(id))
        case .makeBoard(let brief, let title):
            return (clean(title), gist(brief), .canvas)
        case .draw(let brief):
            return ("your drawing", gist(brief), .canvas)
        case .editElement(let edit):
            return ("the circled element", elementGist(edit), .canvas)
        case .showSite:
            return ("the site", "", .canvas)
        case .ask, .say:
            return ("", "", .none)
        }
    }

    /// The brief, shortened to the change itself: "Add a new button…" becomes "new button…".
    static func gist(_ brief: String) -> String {
        var text = brief.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        if text.hasSuffix(".") || text.hasSuffix("!") { text.removeLast() }
        let lower = text.lowercased()
        for prefix in gistPrefixes where lower.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return shorten(text, 90)
    }

    private static let gistPrefixes = [
        "please ", "can you ", "could you ",
        "add a ", "add an ", "add the ", "add ",
        "put a ", "put an ", "put the ", "put ",
        "insert a ", "insert an ", "insert the ", "insert ",
        "make a ", "make an ", "make the ", "make ",
        "change the ", "change ",
        "update the ", "update ",
    ]

    private static func elementGist(_ edit: WalyElementEdit) -> String {
        switch edit.kind {
        case .remove: "removed"
        case .move: "moved"
        case .insert: "new \(edit.snippet?.rawValue ?? "element")"
        case .text: labelled(edit.value, "text")
        case .color: labelled(edit.value, "colour")
        case .backgroundColor: labelled(edit.value, "background")
        case .fontSize: labelled(edit.value, "font size")
        case .addClasses: labelled(edit.value, "classes")
        case .removeClasses: labelled(edit.value, "removed classes")
        }
    }

    private static func labelled(_ value: String?, _ prefix: String) -> String {
        guard let value, let text = filled(value) else { return prefix }
        return "\(prefix) \(text)"
    }

    private static func paneFocus(_ tool: WorkspaceTool) -> WalyResultFocus {
        switch tool {
        case .canvas: .canvas
        case .docs: .docs
        case .browser, .terminal: .none
        }
    }

    private static func targetFocus(_ target: String, id: String) -> WalyResultFocus {
        switch target {
        case "screen": .screen(id)
        case "doc": .doc(id)
        case "flow": .flow(id)
        default: .none
        }
    }

    private static func clean(_ title: String?) -> String {
        guard let title else { return "" }
        return filled(title) ?? ""
    }

    private static func reason(_ detail: String) -> String {
        var text = detail.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? detail
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix(".") { text.removeLast() }
        return shorten(text, 80)
    }

    private static func filled(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func shorten(_ text: String, _ limit: Int) -> String {
        guard text.count > limit, limit > 1 else { return text }
        let end = text.index(text.startIndex, offsetBy: limit - 1)
        let head = text[..<end]
        if let space = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: space) > limit / 2 {
            return head[..<space].trimmingCharacters(in: .whitespaces) + "…"
        }
        return head.trimmingCharacters(in: .whitespaces) + "…"
    }
}
