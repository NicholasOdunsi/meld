import Foundation

/// "Open canvas", "show the browser and …", "new doc. …": handled on the Mac so the
/// pane opens instantly. Anything after the intent is still sent to Waly.
public enum WalyIntent {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(?:open|show|new)\s+(?:(?:the|a|my)\s+)?(docs?|canvas|browser|terminal)\b[\s,.;:!]*(?:and\s+(?:then\s+)?)?"#,
        options: [.caseInsensitive]
    )

    public static func parse(_ utterance: String) -> (tool: WorkspaceTool?, rest: String) {
        let range = NSRange(utterance.startIndex..., in: utterance)
        guard let match = pattern.firstMatch(in: utterance, range: range),
              let nameRange = Range(match.range(at: 1), in: utterance),
              let whole = Range(match.range, in: utterance) else { return (nil, utterance) }
        let name = utterance[nameRange].lowercased()
        let tool: WorkspaceTool? = switch name {
        case "doc", "docs": .docs
        case "canvas": .canvas
        case "browser": .browser
        default: nil
        }
        guard let tool, WorkspaceTool.available.contains(tool) else { return (nil, utterance) }
        let rest = utterance[whole.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (tool, rest)
    }
}
