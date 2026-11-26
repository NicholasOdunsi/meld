public enum PaneShortcutResult: Equatable, Sendable {
    case open(WorkspaceTool), flash(WorkspaceTool), full, ignore
}

/// Which tools are open, in the order they were opened (the order drives the layout).
public struct WorkspacePanes: Equatable, Sendable {
    public private(set) var tools: [WorkspaceTool]

    public init(tools: [WorkspaceTool] = []) { self.tools = Array(tools.filter { WorkspaceTool.available.contains($0) }.prefix(PaneLayout.maxPanes)) }

    public mutating func request(_ tool: WorkspaceTool) -> PaneShortcutResult {
        guard WorkspaceTool.available.contains(tool) else { return .ignore }
        if tools.contains(tool) { return .flash(tool) }
        guard tools.count < PaneLayout.maxPanes else { return .full }
        tools.append(tool)
        return .open(tool)
    }

    public mutating func close(_ tool: WorkspaceTool) { tools.removeAll { $0 == tool } }

    /// A letter only opens a tool when no pane has focus (so typing in Docs or
    /// working in the Canvas never triggers it) and no ⌘/⌃ is held.
    public static func shortcut(key: Character, commandOrControl: Bool, focusedPane: WorkspaceTool?) -> WorkspaceTool? {
        guard !commandOrControl, focusedPane == nil else { return nil }
        return WorkspaceTool(key: key)
    }
}
