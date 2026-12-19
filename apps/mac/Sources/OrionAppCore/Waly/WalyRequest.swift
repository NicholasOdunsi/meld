import Foundation

public struct ScreenCircle: Equatable, Sendable, Codable {
    public struct Element: Equatable, Sendable, Codable {
        public struct Bounds: Equatable, Sendable, Codable {
            public let x, y, width, height: Double
        }
        public let path: [Int]
        public let bounds: Bounds
        public var snippet: String
        public let src: String?
    }
    public let elements: [Element]
    public let jpeg: String?
    public init(elements: [Element], jpeg: String?) {
        self.elements = elements
        self.jpeg = jpeg
    }
}

/// Something the user circled while talking: which pane, and what was under it if known.
public struct WalyCircle: Equatable, Sendable {
    public let tool: WorkspaceTool
    public let detail: String?
    public let screenID: String?
    /// Every design screen this circle covers. Empty means `screenID` is the only one, when it is set.
    public let screenIDs: [String]
    /// Native board identity stays local, separate from the screen data sent for editing.
    public var boardElementIDs: [String: String] = [:]
    public var selections: [String: ScreenCircle] = [:]

    public init(tool: WorkspaceTool, detail: String?, screenID: String? = nil, screenIDs: [String] = []) {
        self.tool = tool
        self.detail = detail
        self.screenID = screenID
        self.screenIDs = screenIDs
    }
}

/// The message Waly sends: what you said, then one context line for the agent.
public enum WalyRequest {
    public static func body(transcript: String, openTools: [WorkspaceTool], focused: WorkspaceTool?,
                            docsName: String?, circles: [WalyCircle], previewPath: String? = nil,
                            stagedLink: URL? = nil, pointedAt: WalyCircle? = nil) -> String {
        var parts: [String] = []
        if !openTools.isEmpty {
            let panes = openTools.map { tool -> String in
                var notes: [String] = []
                if tool == .docs, let docsName { notes.append(docsName) }
                if tool == focused { notes.append("focused") }
                return notes.isEmpty ? tool.title : "\(tool.title) (\(notes.joined(separator: ", ")))"
            }
            parts.append("Open panes: \(panes.joined(separator: ", ")).")
        }
        if let previewPath { parts.append("Preview page: \(previewPath).") }
        if let stagedLink { parts.append("Link: \(stagedLink.absoluteString)") }
        if !circles.isEmpty {
            let items = circles.map { circle in
                circle.detail.map { "\(circle.tool.title) \($0)" } ?? circle.tool.title
            }
            parts.append("Circled: \(items.joined(separator: "; ")).")
        }
        if let pointedAt {
            parts.append("Pointer on: \(pointedAt.detail.map { "\(pointedAt.tool.title) \($0)" } ?? pointedAt.tool.title).")
        }
        let spoken = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        return parts.isEmpty ? spoken : "\(spoken)\n\nWorkspace: \(parts.joined(separator: " "))"
    }
}
