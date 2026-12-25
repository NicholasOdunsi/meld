import Foundation

/// Holds a plan against what is known before any of it runs or is said: the planner's own label for
/// the request, the steps that ran or failed, and which screens are circled or get options. It never
/// reads meaning into the owner's words or the planner's.
public enum WalyPlanReview {
    public enum Verdict: Equatable, Sendable {
        case run(WalyStepPlan)
        /// The plan calls this work but has no step for it. Ask once more, with this in `check`.
        case planAgain(String)
    }

    static let nothingChanged = "I haven't changed anything."
    private static let leftOriginal = "I left the original "

    /// Words the review wrote, which say what was done rather than what the planner claims.
    static func isOwnLine(_ text: String) -> Bool {
        text == nothingChanged || text.hasPrefix(leftOriginal)
    }

    /// `history` is every step tried in this request and `ran` those that worked. `circled` holds the
    /// ids of circled screens, and `identity` turns a screen's key or id into one name for it.
    public static func review(_ plan: WalyStepPlan, snapshot: String, history: [WalyStepRecord], ran: [WalyAgentStep],
                              circled: [String], identity: (String) -> String, mayRetry: Bool,
                              mayEdit: Set<String> = []) -> Verdict {
        var plan = plan
        // A request the planner itself calls work, answered with talk alone, has not been done.
        let tried = history.contains { !["say", "ask", "read_doc"].contains($0.tool) }
        if let type = plan.requestType, type != "answer", !tried, plan.steps.allSatisfy({ $0.tool == "say" }) {
            if mayRetry { return .planAgain(nothingPlanned(type)) }
            return .run(WalyStepPlan(say: nil, steps: [.say(nothingChanged)], done: true, requestType: type))
        }

        let kept = leaveOriginals(&plan, snapshot: snapshot, ran: ran, circled: circled, identity: identity,
                                  mayEdit: mayEdit)

        if plan.steps.contains(where: { WalyAgentStep.changeTools.contains($0.tool) }) {
            // Said before anything has run, so it can only be a promise. Each step shows its own progress.
            plan.say = nil
        } else if history.contains(where: { WalyAgentStep.changeTools.contains($0.tool) }) {
            // Words after the work would be a second report of it. The result line is built from what
            // ran, so the planner only adds an answer, and none once something has failed.
            if plan.requestType != "answer" || history.contains(where: { !$0.ok }) {
                plan.say = nil
                plan.steps.removeAll { $0.tool == "say" }
            }
        } else {
            plan = oneAnswer(plan)
        }
        if let kept { plan.say = kept }
        return .run(plan)
    }

    static func nothingPlanned(_ type: String) -> String {
        "Your plan calls this \(type) work but has no step that does it, so nothing has happened. Return those steps. If no tool does it, set requestType to answer and say so."
    }

    /// Options go beside the original, which stays as it is: no edit of that screen or of a circled
    /// element on it, unless the owner has since asked for it (`mayEdit`). Returns the line to say when
    /// such an edit was left out.
    private static func leaveOriginals(_ plan: inout WalyStepPlan, snapshot: String, ran: [WalyAgentStep],
                                       circled: [String], identity: (String) -> String,
                                       mayEdit: Set<String>) -> String? {
        var originals: [String] = []
        for case .variations(let id, _, _) in ran + plan.steps where !originals.contains(identity(id)) {
            originals.append(identity(id))
        }
        originals.removeAll(where: mayEdit.contains)
        guard !originals.isEmpty else { return nil }
        let circledOriginals = circled.map(identity).filter(originals.contains)
        var skipped: Set<String> = []
        plan.steps.removeAll { step in
            switch step {
            case .editScreen(let id, _) where originals.contains(identity(id)):
                skipped.insert(identity(id))
            case .editElement where !circledOriginals.isEmpty:
                skipped.formUnion(circledOriginals)
            default:
                return false
            }
            return true
        }
        // One that was edited before its options were asked for is not "as it is".
        for case .editScreen(let id, _) in ran { skipped.remove(identity(id)) }

        let names = Dictionary(screenNames(in: snapshot).map { (identity($0.key), $0.value) }) { first, _ in first }
        let left = originals.filter(skipped.contains).map { names[$0] ?? $0 }
        guard let last = left.last else { return nil }
        guard left.count > 1 else { return "\(leftOriginal)\(last) as it is." }
        return capped("\(leftOriginal)\(left.dropLast().joined(separator: ", ")) and \(last) as they are.", 200)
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

    /// When nothing else runs, the say steps are the answer: given once, and in one piece, because a
    /// later bubble replaces an earlier one and one step holds only 200 characters.
    private static func oneAnswer(_ plan: WalyStepPlan) -> WalyStepPlan {
        var parts: [String] = []
        for case .say(let text) in plan.steps where !parts.contains(text) { parts.append(text) }
        guard !parts.isEmpty, plan.steps.allSatisfy({ $0.tool == "say" || $0.tool == "ask" }) else { return plan }
        let rest = plan.steps.filter { $0.tool != "say" }
        var one = plan
        one.say = nil
        one.steps = [.say(parts.joined(separator: " "))] + rest
        return one
    }
}
