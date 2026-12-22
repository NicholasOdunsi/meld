import Foundation

/// Checks a plan before any of it runs or is said. The model plans; these rules hold whatever it plans:
/// a request for a doc makes no screens, a screen that gets options is not edited, a vague request
/// doesn't change many screens unasked, and nothing is claimed that no tool did.
public enum WalyPlanReview {
    public enum Verdict: Equatable, Sendable {
        case run(WalyStepPlan)
        /// Nothing in the plan can run or be said. Ask once more, with this in the `check` field.
        case planAgain(String)
    }

    /// From this many screens, Waly asks first unless the request named them.
    public static let manyScreens = 3
    static let changeAll = "Change all"
    static let changeNone = "No, ask me what to change"
    static let documentOnly = "The owner asked only for a document. Return the doc step, and no step that makes or changes a screen."

    /// `ran` holds the steps that worked in this request. `mayRetry` is false once it has planned again.
    public static func review(_ plan: WalyStepPlan, request: String, snapshot: String, history: [WalyStepRecord],
                              ran: [WalyAgentStep], mayRetry: Bool) -> Verdict {
        var plan = plan
        let answered = history.contains { $0.tool == "ask" && $0.detail.hasPrefix("Owner answered") }

        if !answered, asksOnlyForADocument(request) {
            let kept = plan.steps.filter { !screenTools.contains($0.tool) }
            if kept.count < plan.steps.count {
                let hasDoc = kept.contains { WalyClaims.docTools.contains($0.tool) }
                    || history.contains { $0.ok && WalyClaims.docTools.contains($0.tool) }
                if !hasDoc, mayRetry { return .planAgain(documentOnly) }
                plan.steps = kept
                plan.say = nil
            }
        }

        let names = screenNames(in: snapshot)
        if let original = editedOriginal(plan, ran: ran, names: names, snapshot: snapshot) {
            plan.steps.removeAll { original.steps.contains($0) }
            plan.say = "I left the original \(original.name) as it is."
        }

        // The owner said no to changing many screens, so this request edits none of them.
        if history.contains(where: { $0.tool == "ask" && $0.detail == "Owner answered: \(changeNone)" }),
           plan.steps.contains(where: { $0.tool == "edit_screen" }) {
            plan.steps.removeAll { $0.tool == "edit_screen" }
            plan.say = nil
            if plan.steps.isEmpty { plan.steps = [.say("I haven't changed any screens. Tell me what to change.")] }
        }

        if let question = manyScreensQuestion(plan, request: request, history: history, ran: ran, names: names) {
            return .run(WalyStepPlan(say: nil, steps: [question], done: true))
        }
        return grounded(plan, request: request, snapshot: snapshot, history: history, mayRetry: mayRetry)
    }

    // MARK: - A doc is only a doc

    private static let screenTools: Set<String> = [
        "design_flow", "create_screen", "variations", "edit_screen", "make_board", "draw", "edit_element",
    ]

    /// Doc words and screen-part words. Same lists as DOC_NOUN and BUILD_WORDS in
    /// packages/contracts/src/waly-request.ts; WalyRequestKindTests fails when they drift.
    public static let docNoun = #"(?:docs?|documents?|prd|write-?up|spec)"#
    public static let buildWords = #"(?:screens?|pages?|flows?|mockups?|prototypes?|onboarding|variations?|options?|links?|buttons?|header|footer|nav(?:bar|igation)?|menus?|fields?|forms?|cards?|sections?|modals?|banners?|icons?|logos?|tabs?)"#

    /// "write a doc about…", where the doc word isn't a screen part ("make the docs page").
    public static func asksForADocument(_ text: String) -> Bool {
        matches(text, #"\b(write|draft|create|make|give|start|prepare|put together)\s+(me\s+|us\s+)?(up\s+)?(a|an|the|my|our|this|that)?\s*(short|quick|brief|new|full|one-page|product|design)?\s*"# + docNoun + #"\b"#)
            && !matches(text, #"\b"# + docNoun + #"\s+"# + buildWords + #"\b"#)
    }

    /// True when the words ask for a doc and nothing else, or say not to build anything yet.
    /// Any other clause that asks for work makes it false, and the plan's own type decides.
    public static func asksOnlyForADocument(_ request: String) -> Bool {
        let text = request.lowercased().replacingOccurrences(of: "’", with: "'")
        if matches(text, #"\b(?:don'?t|do not)\s+(?:build|design)\s+(?:anything|any\s?thing|(?:any\s+)?screens?)\b(?=\s*(?:$|[.,;!]|yet|till|until|before|for now))|\bno\s+(?:screens?|designs?|mockups?)\s+(?:yet|for now)\b|\bjust\s+(?:the\s+)?words\b"#) {
            return true
        }
        let clauses = text.replacingOccurrences(of: #"\b(?:and|then|also|plus)\b"#, with: ",", options: .regularExpression)
            .split { ",.;!?\n".contains($0) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard clauses.contains(where: asksForADocument) else { return false }
        return !clauses.contains { clause in
            !asksForADocument(clause) && (
                matches(clause, #"^(?:(?:please|now|first|next|can you|could you|i want|i need)\s+)*(?:make|add|design|build|create|change|redesign|restyle|give|show|edit|update|fix|put|turn|draw|move|remove|plan|do)\b"#)
                    || matches(clause, #"^(?:a|an|the|some|\d+)\s.*\b(?:screens?|pages?|flows?|mockups?|prototypes?|options?|versions?)\b"#))
        }
    }

    // MARK: - Options leave the original alone

    private static func editedOriginal(_ plan: WalyStepPlan, ran: [WalyAgentStep], names: [String: String],
                                       snapshot: String) -> (name: String, steps: [WalyAgentStep])? {
        let originals = (ran + plan.steps).compactMap { step -> String? in
            if case .variations(let id, _, _) = step { return id.lowercased() }
            return nil
        }
        guard !originals.isEmpty else { return nil }
        let circled = snapshot.split(separator: "\n").first { $0.hasPrefix("Circled: ") }?.lowercased() ?? ""
        for id in originals {
            let name = names[id] ?? id
            let steps = plan.steps.filter { step in
                switch step {
                case .editScreen(let edited, _): edited.lowercased() == id
                case .editElement: circled.contains("“\(name.lowercased())”")
                default: false
                }
            }
            if !steps.isEmpty { return (name, steps) }
        }
        return nil
    }

    // MARK: - Many screens

    private static func manyScreensQuestion(_ plan: WalyStepPlan, request: String, history: [WalyStepRecord],
                                            ran: [WalyAgentStep], names: [String: String]) -> WalyAgentStep? {
        // Only the answer counts: Waly's own question says "Change all" too.
        guard !history.contains(where: { $0.tool == "ask" && $0.detail.hasPrefix("Owner answered: \(changeAll)") }) else { return nil }
        var ids: [String] = []
        for case .editScreen(let id, _) in ran + plan.steps where !ids.contains(id.lowercased()) { ids.append(id.lowercased()) }
        guard ids.count >= manyScreens else { return nil }
        let vague = matches(request, #"\b(?:better|nicer|prettier|cooler|cleaner|improve|polish|fix|clean up|good|great|pop)\b"#)
        let whole = matches(request, #"\b(?:all|every|each|entire|whole|everything|everywhere|screens|pages)\b"#)
        let titles = ids.map { names[$0] ?? $0 }
        let named = titles.allSatisfy { request.lowercased().contains($0.lowercased()) }
        if named || (whole && !vague) { return nil }
        let shown = titles.prefix(3).joined(separator: ", ")
        let rest = titles.count - 3
        let list = capped(rest > 0 ? "\(shown) and \(rest) more" : shown, 120)
        return .ask(question: "That would change \(ids.count) screens: \(list). Change all of them?",
                    answers: ["\(changeAll) \(ids.count)", changeNone])
    }

    /// Key to name, from the snapshot's "Screen home: Home (mobile)" lines.
    static func screenNames(in snapshot: String) -> [String: String] {
        var names: [String: String] = [:]
        for line in snapshot.split(separator: "\n") where line.hasPrefix("Screen ") {
            guard let colon = line.range(of: ": "), let end = line.range(of: " (", options: .backwards),
                  colon.upperBound < end.lowerBound else { continue }
            let key = line[line.index(line.startIndex, offsetBy: 7)..<colon.lowerBound].lowercased()
            names[key] = String(line[colon.upperBound..<end.lowerBound])
        }
        return names
    }

    // MARK: - Say only what happened

    private static func grounded(_ plan: WalyStepPlan, request: String, snapshot: String, history: [WalyStepRecord],
                                 mayRetry: Bool) -> Verdict {
        var plan = plan
        let working = plan.steps.contains { $0.tool != "say" && $0.tool != "ask" }
        if !working { plan = oneAnswer(plan) }
        let tools = Set(history.filter(\.ok).map(\.tool) + plan.steps.map(\.tool))

        func claim(in text: String) -> WalyClaims.Claim? {
            WalyClaims.find(in: text, request: request, tools: tools, known: snapshot + "\nDocs Canvas Browser site")
        }
        var wrong: (text: String, claim: WalyClaims.Claim)?
        if let say = plan.say, let found = claim(in: say) {
            wrong = (say, found)
            plan.say = found.line
        }
        plan.steps = plan.steps.map { step in
            switch step {
            case .say(let text):
                guard let found = claim(in: text) else { return step }
                wrong = wrong ?? (text, found)
                return .say(found.line)
            case .ask(let question, _):
                guard let gap = WalyClaims.offer(in: question) else { return step }
                wrong = wrong ?? (question, .gap(gap))
                return .say(gap.line)
            default:
                return step
            }
        }
        guard let wrong else { return .run(plan) }
        if working { return .run(plan) }
        if mayRetry { return .planAgain(correction(of: wrong.text)) }
        return .run(WalyStepPlan(say: nil, steps: [.say(wrong.claim.line)], done: true))
    }

    /// When nothing else runs, the say steps are the answer: given once, and in one piece, because a
    /// later bubble replaces an earlier one and one step holds only 200 characters.
    private static func oneAnswer(_ plan: WalyStepPlan) -> WalyStepPlan {
        var parts: [String] = []
        for case .say(let text) in plan.steps where !parts.contains(text) { parts.append(text) }
        guard !parts.isEmpty else { return plan }
        let rest = plan.steps.filter { $0.tool != "say" }
        return WalyStepPlan(say: nil, steps: [.say(parts.joined(separator: " "))] + rest, done: plan.done)
    }

    static func correction(of text: String) -> String {
        "No step ran, so nothing was done, but your last answer was “\(capped(text, 160))”. Return the steps that do it. If no tool does it, return one say step that says plainly what you can't do and offers the closest thing you can do."
    }
}
