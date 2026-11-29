/// Workspace tools and their letter shortcuts. The letter is the empty-workspace shortcut.
public enum WorkspaceTool: String, CaseIterable, Codable, Sendable {
    case docs, canvas, browser, terminal

    /// Terminal remains implemented for when it is enabled again.
    public static let available: [WorkspaceTool] = [.docs, .canvas, .browser]

    public var key: Character {
        switch self {
        case .docs: "d"
        case .canvas: "c"
        case .browser: "o"
        case .terminal: "t"
        }
    }

    public var title: String {
        switch self {
        case .docs: "Docs"
        case .canvas: "Canvas"
        case .browser: "Browser"
        case .terminal: "Terminal"
        }
    }

    public init?(key: Character) {
        guard let tool = Self.available.first(where: { $0.key == Character(key.lowercased()) }) else { return nil }
        self = tool
    }
}
