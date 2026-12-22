import Foundation

/// Things the owner may ask for that no tool does. `line` is what Waly says instead of claiming it.
public enum WalyGap: CaseIterable, Equatable, Sendable {
    case delete, undo, stop, rename, move, reminder, browse, publish, export

    public var line: String {
        switch self {
        case .delete: "I can't delete that, so it's still there. You can delete it yourself on Canvas or in Docs."
        case .undo: "I can't undo that, so nothing was changed back. Tell me how it should look and I'll edit it."
        case .stop: "I can't stop a job I've already moved on from, so it will finish. Esc stops me while I'm still on it."
        case .rename: "I can't rename that, so the name is the same. I can change the title shown inside a screen."
        case .move: "I can't move things on Canvas, so it's where it was. You can drag it yourself."
        case .reminder: "I can't set reminders or to-dos, so nothing was saved. I can add it to one of your docs."
        case .browse: "I can't look at other websites. Tell me what you like about it and I'll design from that."
        case .publish: "I can't publish or connect a database. I can design the screens or write the plan for it."
        case .export: "I can't export. Your designs stay on Canvas."
        }
    }
}

/// Finds words that say something was done, or is being done, when no tool did it.
public enum WalyClaims {
    public enum Claim: Equatable, Sendable {
        /// Says it did something no tool can do.
        case gap(WalyGap)
        /// Says it did something a tool could do, but none ran.
        case nothingRan

        public var line: String {
            switch self {
            case .gap(let gap): gap.line
            case .nothingRan: "I haven't changed anything yet. Tell me what to change and I'll do it."
            }
        }
    }

    /// Tools that change the project. Opening a pane or answering is not a change.
    public static let changeTools: Set<String> = [
        "write_doc", "edit_doc", "design_flow", "create_screen", "variations", "edit_screen",
        "make_board", "draw", "edit_element", "show_site",
    ]
    static let docTools: Set<String> = ["write_doc", "edit_doc"]

    /// The first false claim in `text`. `tools` are the ones that ran, plus the ones about to run.
    /// `known` is the project snapshot: "Opening Login" is true only when there is a Login to open.
    public static func find(in text: String, request: String, tools: Set<String>, known: String) -> Claim? {
        let changed = !tools.isDisjoint(with: changeTools)
        let answering = isQuestion(request)
        for sentence in sentences(text) where !isHedged(sentence) {
            if let gap = gap(in: sentence, request: request, tools: tools, changed: changed) { return .gap(gap) }
            guard !changed else { continue }
            if let opened = opened(in: sentence) {
                if !known.lowercased().contains(opened) { return .gap(.browse) }
                continue
            }
            if matches(sentence, claimed(anyVerb)) || (!answering && matches(sentence, gerund(anyVerb))) { return .nothingRan }
        }
        return nil
    }

    /// The thing an `ask` step offers to do but can't. Removing part of a screen is an edit, so it is fine.
    public static func offer(in question: String) -> WalyGap? {
        guard !isHonest(question) else { return nil }
        if matches(question, #"\b(?:delete|remove|get rid of|discard)\b"# + wholeThing) { return .delete }
        if matches(question, #"^(?:(?:do you want (?:me )?to|should i|shall i|want me to)\s+)?(?:undo|revert)\b"#) { return .undo }
        if matches(question, #"\brename\b"# + wholeThing) { return .rename }
        if matches(question, #"\b(?:export|publish|deploy)\b"#) { return matches(question, #"\bexport\b"#) ? .export : .publish }
        return nil
    }

    // MARK: - Sentences

    private static func sentences(_ text: String) -> [String] {
        text.replacingOccurrences(of: "’", with: "'")
            .split { ".!;\n—–".contains($0) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    /// An honest "can't", advice to the owner, a question, or a plan that waits for something.
    private static func isHedged(_ sentence: String) -> Bool {
        isHonest(sentence) || sentence.hasSuffix("?")
            || matches(sentence, #"^you\b|\b(?:if|once|when|unless|would you|want me|tell me)\b"#)
    }

    private static func isHonest(_ text: String) -> Bool {
        matches(text, #"\b(?:can['’]?t|cannot|can not|unable|not able|don['’]t have|isn['’]t|no way|no tool|haven['’]t|won['’]t|didn['’]t)\b"#)
    }

    static func isQuestion(_ request: String) -> Bool {
        request.contains("?") || matches(request, #"^\W*(?:what|why|how|when|who|where|which|is|are|do|does|should|tell me|talk me|explain|remind me what)\b"#)
    }

    // MARK: - Claims

    private static let opening = #"^(?:(?:ok(?:ay)?|sure|got it|great|alright|yes|yep|done|confirmed|no problem)\b[\s,:]*)*"#
    private static let subject = #"(?:i'll|i will|i'm|i am|i've|i have|let me|we'll)\s+(?:(?:now|just|also|already|go ahead and)\s+)*"#
    private static let anyVerb = "(?:add|build|chang|creat|delet|design|draft|draw|edit|fix|generat|mak|mov|put|redesign|remov|renam|replac|restor|restyl|revert|review|sav|schedul|shorten|stop|swap|undo|updat|writ|wrote|made|built|look at|check|grab|captur|cancel|adjust|appl|turn)"
    private static let wholeThing = #"\s+(?:(?!from\b|on\b|in\b|at\b|of\b)\S+\s+){0,6}?(?:screens?|docs?|documents?|flows?|options?|versions?|projects?|boards?)\b(?!\s+(?:from|on|in|at|of)\b)"#

    /// "I'll remove…", "I've removed…", "Removed the…".
    private static func claimed(_ verb: String) -> String {
        "\(opening)\(subject)\(verb)|\(opening)(?:deleted|removed|updated|changed|added|moved|renamed|stopped|cancelled|restored|reverted)(?:\\s+(?:the|your|that|it|them|all|both|this|those|these|\\d)\\b|$)"
    }

    /// "Removing…", with "Okay," allowed before it.
    private static func gerund(_ verb: String) -> String {
        "\(opening)\(verb)\\w*ing\\b"
    }

    private static func says(_ sentence: String, _ verb: String) -> Bool {
        matches(sentence, "\(opening)\(subject)\(verb)|\(gerund(verb))|\(opening)\(verb)\\w*ed\\b")
    }

    private static func gap(in sentence: String, request: String, tools: Set<String>, changed: Bool) -> WalyGap? {
        if tools.isDisjoint(with: docTools),
           matches(sentence, #"\bi'll remind you\b|\b(?:reminder|to-?dos?)\b.{0,30}\b(?:noted|set|saved|added|created)\b|\b(?:set|saved|added|noted)\b.{0,30}\b(?:reminder|to-?dos?)\b"#)
            || matches(sentence, #"^noted\b"#) && matches(request, #"\bremind|\bto[- ]?dos?\b"#) {
            return .reminder
        }
        if says(sentence, "export") { return .export }
        if says(sentence, "(?:publish|deploy)") { return .publish }
        if says(sentence, "brows") { return .browse }
        let deletes = "(?:delet|remov|discard|get rid of|getting rid of|clear)"
        let passive = #"\b(?:will be|has been|have been|is being|are being|is|are)\s+(?:(?:now|permanently|all)\s+)*(?:deleted|removed)\b"#
        // Removing a whole screen or doc is never an edit. Removing a part of one can be.
        if says(sentence, deletes), matches(sentence, #"\b\w+"# + wholeThing) { return .delete }
        guard !changed else { return nil }
        if says(sentence, deletes) || matches(sentence, passive) { return .delete }
        if says(sentence, "(?:undo|undid|revert|restor|roll)") { return .undo }
        if says(sentence, "(?:stop|cancel|paus|halt)") { return .stop }
        if says(sentence, "renam") { return .rename }
        if says(sentence, "(?:mov|bring|put|plac|reposition|rearrang)"),
           matches(sentence, #"\b(?:next to|beside|alongside|above|below|under|on canvas|on the canvas)\b"#) || says(sentence, "mov") {
            return .move
        }
        return nil
    }

    /// The first word after "Opening…": what it says it opened.
    private static func opened(in sentence: String) -> String? {
        let pattern = "\(opening)(?:\(subject)(?:open|visit|go to|pull up)|(?:opening|opened|visiting|going to|pulling up))\\s+(?:(?:up|the|a|an|your|our|that|this|it|for|you)\\s+)*"
        guard let range = sentence.range(of: pattern, options: .regularExpression) else {
            return matches(sentence, "\(opening)(?:\(subject)(?:open|visit)|opening|opened)\\b") ? "" : nil
        }
        return sentence[range.upperBound...].split { !$0.isLetter && !$0.isNumber }.first.map(String.init) ?? ""
    }
}

func matches(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
}
