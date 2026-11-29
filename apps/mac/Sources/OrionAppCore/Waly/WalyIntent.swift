import Foundation

/// "Open canvas", "show the browser and …", "new doc. …": handled on the Mac so the
/// pane opens instantly. Anything after the intent is still sent to Waly.
public enum WalyIntent {
    private static let pattern = try! NSRegularExpression(
        pattern: #"^\s*(?:open|show|new)\s+(?:(?:the|a|my)\s+)?(docs?|canvas|browser|terminal)\b[\s,.;:!]*(?:and\s+(?:then\s+)?)?"#,
        options: [.caseInsensitive]
    )
    private static let websiteEdit = try! NSRegularExpression(
        pattern: #"^\s*edit the website\b[\s,.;:!]*"#, options: [.caseInsensitive]
    )
    private static let developmentServer = try! NSRegularExpression(
        pattern: #"(?:^|\b(?:and|then)\b)[\s,]*(?:(?:please|can you|could you|let's)[, ]+)*(?:start|run|launch|open|spin up) (?:up )?(?:(?:a|the|its|our) )?(?:local )?(?:development|dev) server\b"#,
        options: [.caseInsensitive]
    )
    private static let repositorySetup = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:please|can you|could you)[, ]+)*(?:set up|prepare) (?:this|the|my) (?:repo|repository)[.!?]?\s*$"#,
        options: [.caseInsensitive]
    )
    private static let repositoryExplanation = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:please|can you|could you)[, ]+)*(?:(?:understand|inspect|explain|describe|summari[sz]e|walk me through|tell me about|what(?:'s| is)) (?:this|the|my) (?:repo|repository|code|codebase|code base|project))[.!?]*\s*$"#,
        options: [.caseInsensitive]
    )
    private static let siteOnCanvas = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:please|can you|could you)[, ]+)*(?:show(?: me)?|put|display|open|add) (?:(?:this|the|my|our) )?(?:(?:live|running) )?(?:site|website|preview) (?:on|in|to|onto) (?:the |my )?canvas[.!?]*\s*$"#,
        options: [.caseInsensitive]
    )

    public static func showsSiteOnCanvas(_ utterance: String) -> Bool {
        siteOnCanvas.firstMatch(in: utterance, range: NSRange(utterance.startIndex..., in: utterance)) != nil
    }

    private static let editDirective = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:please|can you|could you|let's)[, ]+)*(?:make|change|edit|update|replace|move|remove|add|resize|redesign|fix|set|turn|rename)\b"#,
        options: [.caseInsensitive]
    )

    public static func startsDevelopmentServer(_ utterance: String) -> Bool {
        let range = NSRange(utterance.startIndex..., in: utterance)
        return developmentServer.firstMatch(in: utterance, range: range) != nil
            || repositorySetup.firstMatch(in: utterance, range: range) != nil
    }

    /// "Understand the repo", "explain this codebase": Waly reads it and answers in the bubble.
    public static func explainsRepository(_ utterance: String) -> Bool {
        let range = NSRange(utterance.startIndex..., in: utterance)
        return repositoryExplanation.firstMatch(in: utterance, range: range) != nil
    }

    public static func viewsStagedLink(_ utterance: String) -> Bool {
        let command = utterance.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return ["open it", "show it", "view it", "open the link", "show the link", "view the link",
                "open this link", "show this link", "view this link", "view on github", "open github"].contains(command)
    }

    private static let deictic = try! NSRegularExpression(
        pattern: #"\b(?:this|that|these|those|here|it)\b"#, options: [.caseInsensitive]
    )

    /// "Make this blue", "what is that": the words point at something on screen.
    public static func refersToSomethingOnScreen(_ utterance: String) -> Bool {
        deictic.firstMatch(in: utterance, range: NSRange(utterance.startIndex..., in: utterance)) != nil
    }

    public static func editsSelection(_ utterance: String) -> Bool {
        editDirective.firstMatch(in: utterance, range: NSRange(utterance.startIndex..., in: utterance)) != nil
    }

    /// Only the explicit command runs Build. Questions about edits still go to chat.
    public static func websiteEditPrompt(_ utterance: String) -> String? {
        let range = NSRange(utterance.startIndex..., in: utterance)
        guard let match = websiteEdit.firstMatch(in: utterance, range: range),
              let prefix = Range(match.range, in: utterance) else { return nil }
        return utterance[prefix.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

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
