import Foundation

/// One open pane, with the doc name when Docs is showing one.
public struct WalySnapshotPane: Equatable, Sendable {
    public var tool: WorkspaceTool
    public var detail: String?

    public init(tool: WorkspaceTool, detail: String? = nil) {
        self.tool = tool
        self.detail = detail
    }
}

/// A project doc as Waly sees it. `updatedAt` orders the list; `updatedLabel` is what the text shows.
public struct WalySnapshotDoc: Equatable, Sendable {
    public var id: String
    public var title: String
    public var updatedAt: Date?
    public var updatedLabel: String?
    public var text: String
    public var isOpen: Bool

    public init(id: String, title: String, updatedAt: Date? = nil, updatedLabel: String? = nil,
                text: String, isOpen: Bool = false) {
        self.id = id
        self.title = title
        self.updatedAt = updatedAt
        self.updatedLabel = updatedLabel
        self.text = text
        self.isOpen = isOpen
    }
}

/// A Canvas screen. A board is listed with the boards, not with the screens.
public struct WalySnapshotScreen: Equatable, Sendable {
    public var key: String
    public var name: String
    public var formFactor: String
    public var flow: String?
    public var markedBoard: Bool

    public init(key: String, name: String, formFactor: String, flow: String? = nil, markedBoard: Bool = false) {
        self.key = key
        self.name = name
        self.formFactor = formFactor
        self.flow = flow
        self.markedBoard = markedBoard
    }
}

public struct WalySnapshotFlow: Equatable, Sendable {
    public var name: String
    public var screens: [String]

    public init(name: String, screens: [String]) {
        self.name = name
        self.screens = screens
    }
}

public struct WalyRecentRequest: Equatable, Sendable {
    public var request: String
    public var did: String

    public init(request: String, did: String) {
        self.request = request
        self.did = did
    }
}

/// Everything the snapshot is built from. The Mac fills this from the workspace and the frame.
public struct WalySnapshotInput: Equatable, Sendable {
    public var projectName: String
    public var panes: [WalySnapshotPane]
    public var focused: WorkspaceTool?
    public var circled: [String]
    public var pointed: String?
    public var docs: [WalySnapshotDoc]
    public var screens: [WalySnapshotScreen]
    public var flows: [WalySnapshotFlow]
    public var linkedSite: String?
    public var previewRunning: Bool
    public var recent: [WalyRecentRequest]
    public var jobs: [WalySnapshotJob]

    public init(projectName: String, panes: [WalySnapshotPane] = [], focused: WorkspaceTool? = nil,
                circled: [String] = [], pointed: String? = nil, docs: [WalySnapshotDoc] = [],
                screens: [WalySnapshotScreen] = [], flows: [WalySnapshotFlow] = [],
                linkedSite: String? = nil, previewRunning: Bool = false, recent: [WalyRecentRequest] = [],
                jobs: [WalySnapshotJob] = []) {
        self.projectName = projectName
        self.panes = panes
        self.focused = focused
        self.circled = circled
        self.pointed = pointed
        self.docs = docs
        self.screens = screens
        self.flows = flows
        self.linkedSite = linkedSite
        self.previewRunning = previewRunning
        self.recent = recent
        self.jobs = jobs
    }
}

/// The project as a capped block of text. Least important lines go first when it is over the cap.
public enum WalyProjectSnapshot {
    /// UTF-16 code units, the same limit the step task's snapshot field uses.
    public static let maxCharacters = 16_000
    public static let maxDocs = 8
    public static let docPreviewCharacters = 600
    public static let openDocCharacters = 12_000

    /// A screen is a board when something already marked it, or when its name or key starts with `board-`.
    public static func isBoard(name: String, key: String, marked: Bool) -> Bool {
        marked || name.hasPrefix("board-") || key.hasPrefix("board-")
    }

    public static func render(_ input: WalySnapshotInput) -> String {
        var pieces: [Piece] = []
        let name = input.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        pieces.append(Piece(priority: 100, text: """
        Project: \(name.isEmpty ? "Untitled" : name)
        The product is the project, never Orion.
        """))
        // An older app shows only the last say step, so the planner splits an answer only when told.
        pieces.append(Piece(priority: 95, text: "Long answers: up to 4 say steps are shown together."))
        if let panes = paneLine(input.panes, focused: input.focused) {
            pieces.append(Piece(priority: 90, text: panes))
        }
        if !input.circled.isEmpty {
            pieces.append(Piece(priority: 90, text: "Circled: \(input.circled.joined(separator: "; "))."))
        }
        if let pointed = input.pointed, !pointed.isEmpty {
            pieces.append(Piece(priority: 90, text: "Pointer on: \(pointed)."))
        }
        pieces.append(contentsOf: docPieces(input.docs))
        let boards = input.screens.filter { isBoard(name: $0.name, key: $0.key, marked: $0.markedBoard) }
        let screens = input.screens.filter { !isBoard(name: $0.name, key: $0.key, marked: $0.markedBoard) }
        pieces.append(contentsOf: lines(screens.enumerated().map { index, screen in
            var line = "Screen \(screen.key): \(screen.name) (\(screen.formFactor))"
            if let flow = screen.flow, !flow.isEmpty { line += " in \(flow)" }
            return (40 + max(0, 20 - index), line)
        }))
        pieces.append(contentsOf: lines(input.flows.enumerated().map { index, flow in
            let names = flow.screens.joined(separator: ", ")
            let line = names.isEmpty ? "Flow \(flow.name)" : "Flow \(flow.name): \(names)"
            return (50 + max(0, 20 - index), line)
        }))
        pieces.append(contentsOf: lines(boards.enumerated().map { index, board in
            (30 + max(0, 20 - index), "Board \(board.key): \(board.name)")
        }))
        let site = input.linkedSite?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        pieces.append(Piece(priority: 85, text: "Linked site: \(site.isEmpty ? "none" : site)"))
        pieces.append(Piece(priority: 85, text: "Preview running: \(input.previewRunning ? "yes" : "no")"))
        let running = WalyJobs.snapshotLine(input.jobs)
        if !running.isEmpty {
            pieces.append(Piece(priority: 92, text: running))
        }
        let recent = Array(input.recent.suffix(3))
        pieces.append(contentsOf: lines(recent.enumerated().map { index, item in
            // Oldest first in the list, and oldest dropped first.
            (10 + index, "Recent: \"\(item.request)\" → \(item.did)")
        }))

        func joined() -> String {
            pieces.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        while joined().utf16.count > maxCharacters {
            let candidates = pieces.indices.filter { pieces[$0].priority < 100 }
            guard let index = candidates.min(by: { left, right in
                if pieces[left].priority != pieces[right].priority {
                    return pieces[left].priority < pieces[right].priority
                }
                return left > right
            }) else { break }
            pieces.remove(at: index)
        }
        let text = joined()
        guard text.utf16.count > maxCharacters else { return text }
        return capped(text, maxCharacters)
    }

    private struct Piece {
        var priority: Int
        var text: String
    }

    private static func lines(_ rows: [(Int, String)]) -> [Piece] {
        rows.map { Piece(priority: $0.0, text: $0.1) }
    }

    private static func paneLine(_ panes: [WalySnapshotPane], focused: WorkspaceTool?) -> String? {
        let shown = panes.filter { WorkspaceTool.available.contains($0.tool) }
        guard !shown.isEmpty else { return nil }
        let parts = shown.map { pane -> String in
            var notes: [String] = []
            if let detail = pane.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                notes.append(detail)
            }
            if pane.tool == focused { notes.append("focused") }
            return notes.isEmpty ? pane.tool.title : "\(pane.tool.title) (\(notes.joined(separator: ", ")))"
        }
        return "Open panes: \(parts.joined(separator: ", "))."
    }

    /// The open doc first, in full, then the other docs newest first. At most eight.
    private static func docPieces(_ docs: [WalySnapshotDoc]) -> [Piece] {
        let open = docs.first { $0.isOpen }
        let rest = docs.enumerated().filter { !$0.element.isOpen }.sorted { left, right in
            switch (left.element.updatedAt, right.element.updatedAt) {
            case let (leftDate?, rightDate?) where leftDate != rightDate:
                return leftDate > rightDate
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                return left.offset < right.offset
            }
        }.map(\.element)
        var chosen: [WalySnapshotDoc] = []
        if let open { chosen.append(open) }
        for doc in rest where chosen.count < maxDocs { chosen.append(doc) }
        if chosen.isEmpty { chosen = Array(rest.prefix(maxDocs)) }

        var pieces: [Piece] = []
        for (index, doc) in chosen.enumerated() {
            let heading = docHeading(doc)
            if doc.isOpen, doc.id == open?.id {
                let body = capped(doc.text, openDocCharacters)
                let parts = split(body, size: 1_000)
                if parts.isEmpty {
                    pieces.append(Piece(priority: 80, text: heading))
                } else {
                    for (part, text) in parts.enumerated() {
                        let priority = 80 - part
                        pieces.append(Piece(priority: priority, text: part == 0 ? "\(heading)\n\(text)" : text))
                    }
                }
            } else {
                let preview = capped(doc.text.trimmingCharacters(in: .whitespacesAndNewlines), docPreviewCharacters)
                let text = preview.isEmpty ? heading : "\(heading)\n\(preview)"
                // Later docs are older. They drop before the newer ones and before the open doc.
                pieces.append(Piece(priority: 25 - index, text: text))
            }
        }
        return pieces
    }

    private static func docHeading(_ doc: WalySnapshotDoc) -> String {
        var line = "Doc \(doc.id): \(doc.title.isEmpty ? "Untitled" : doc.title)"
        if doc.isOpen { line += " (open)" }
        if let label = doc.updatedLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            line += " updated \(label)"
        }
        return line
    }

    private static func split(_ text: String, size: Int) -> [String] {
        var parts: [String] = []
        var rest = text
        while !rest.isEmpty {
            let part = capped(rest, size)
            if part.isEmpty { break }
            parts.append(part)
            if part == rest { break }
            rest = String(rest.dropFirst(part.count))
        }
        return parts
    }
}

func capped(_ text: String, _ maxUnits: Int) -> String {
    guard maxUnits > 0, text.utf16.count > maxUnits else { return maxUnits > 0 ? text : "" }
    let units = text.utf16
    let end = units.index(units.startIndex, offsetBy: maxUnits)
    if let index = String.Index(end, within: text) { return String(text[..<index]) }
    let back = units.index(end, offsetBy: -1, limitedBy: units.startIndex) ?? units.startIndex
    guard let index = String.Index(back, within: text) else { return "" }
    return String(text[..<index])
}
