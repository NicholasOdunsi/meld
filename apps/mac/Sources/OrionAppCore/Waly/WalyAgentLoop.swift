import Foundation

public struct WalyAgentBudget: Equatable, Sendable {
    public var rounds: Int
    public var steps: Int

    public init(rounds: Int = 0, steps: Int = 0) {
        self.rounds = rounds
        self.steps = steps
    }
}

/// What running one step did. A look or a failure makes the loop plan again.
public enum WalyStepEffect: Equatable, Sendable {
    case ok(WalyStepNote)
    case failed(WalyStepNote)
    case looked(String)
    case asked(question: String, answers: [String])
    case cancelled
}

public struct WalyAgentStop: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case finished
        case taskFailed
        case cancelled
        case waiting(question: String, answers: [String])
    }

    public var kind: Kind
    public var history: [WalyStepRecord]
    public var budget: WalyAgentBudget
    /// The steps that worked. An answered question resumes with them.
    public var ran: [WalyAgentStep]

    public init(kind: Kind, history: [WalyStepRecord], budget: WalyAgentBudget, ran: [WalyAgentStep] = []) {
        self.kind = kind
        self.history = history
        self.budget = budget
        self.ran = ran
    }
}

/// Plans, runs the steps, and plans again only after a look, a failure, or `done: false`.
/// Every plan goes through `WalyPlanReview` first. Before the loop finishes work with several parts,
/// one extra round asks whether every part was done.
@MainActor
public enum WalyAgentLoop {
    public static let maxRounds = 6
    public static let maxSteps = 12
    /// A looked-up doc is reported back, but not so much of it that the next plan cannot be sent.
    public static let lookCharacters = 12_000
    /// Sent once, in the instruction's `check` field, after the planned steps have run.
    public static let completenessQuestion = "Has every part of the request been done? If not, return only the missing steps; if yes, return no steps and done=true."

    /// Tools that do what the owner asked for. Opening or focusing a pane is not one of them.
    public static let contentTools: Set<String> = [
        "read_doc", "write_doc", "edit_doc", "design_flow", "create_screen", "variations", "edit_screen",
        "make_board", "draw", "edit_element", "show_site", "ask", "say",
    ]

    /// A single-part request that already has a content step skips the extra round. So does a request
    /// that led only to talk under the planner's own label, which would only be given twice.
    public static func needsCompletenessCheck(request: String, tools: [String], labelled: Bool = false) -> Bool {
        if labelled, !tools.isEmpty, tools.allSatisfy({ ["say", "ask", "read_doc"].contains($0) }) { return false }
        if !hasSeveralParts(request), tools.contains(where: { contentTools.contains($0) }) {
            return false
        }
        return true
    }

    private static let answerPrefix = "Owner answered: "

    /// The history line for the button the owner pressed.
    public static func answerRecord(_ answer: String) -> WalyStepRecord {
        WalyStepRecord(tool: "ask", ok: true, detail: answerPrefix + answer)
    }

    /// The buttons are the planner's, and its permission questions are answered "Yes" or "No".
    private static func saidNo(_ history: [WalyStepRecord]) -> Bool {
        guard let last = history.last, last.tool == "ask", last.detail.hasPrefix(answerPrefix) else { return false }
        return last.detail.dropFirst(answerPrefix.count).lowercased().split { !$0.isLetter }.first == "no"
    }

    /// "then", a second sentence, and the other joins that mean the owner asked for two things.
    public static func hasSeveralParts(_ request: String) -> Bool {
        let lowered = request.lowercased()
        let markers = [" then ", ", then", " and then ", " after that", " afterwards", " also ", " as well", ";"]
        if markers.contains(where: { lowered.contains($0) }) { return true }
        let sentences = request.split { ".!?".contains($0) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return sentences.count >= 2
    }

    public static func run(request: String,
                           snapshot: @MainActor () -> String,
                           plan: @MainActor (String, String, [WalyStepRecord], String?) async -> WalyStepPlan?,
                           perform: @MainActor (WalyAgentStep) async -> WalyStepEffect,
                           say: @MainActor (String) -> Void,
                           stillWanted: @MainActor () -> Bool,
                           history: [WalyStepRecord] = [],
                           budget: WalyAgentBudget = .init(),
                           ran earlier: [WalyAgentStep] = [],
                           circled: [String] = [],
                           identity: @MainActor (String) -> String = { $0.lowercased() }) async -> WalyAgentStop {
        var history = history
        var budget = budget
        var checked = false
        var corrected = false
        var pendingCheck: String?
        var ran = earlier
        var owed: [OwedStep] = []
        func stop(_ kind: WalyAgentStop.Kind) -> WalyAgentStop {
            WalyAgentStop(kind: kind, history: history, budget: budget, ran: ran)
        }
        // "No" ends the request: nothing else changes, whatever a new plan would say.
        if saidNo(history) {
            if !history.contains(where: { $0.ok && WalyAgentStep.changeTools.contains($0.tool) }) {
                let line = "Okay, I haven't changed anything."
                say(line)
                history.append(WalyStepRecord(tool: "say", ok: true, detail: line))
            }
            return stop(.finished)
        }
        while budget.rounds < maxRounds, budget.steps < maxSteps {
            guard stillWanted() else { return stop(.cancelled) }
            budget.rounds += 1
            let check = pendingCheck
            pendingCheck = nil
            let project = snapshot()
            let planned = await plan(request, project, history, check)
            guard stillWanted() else { return stop(.cancelled) }
            guard var planned else {
                return stop(history.isEmpty && budget.steps == 0 ? .taskFailed : .finished)
            }
            switch WalyPlanReview.review(planned, snapshot: project, history: history, ran: ran, circled: circled,
                                         identity: identity, mayRetry: !corrected && budget.rounds < maxRounds) {
            case .run(let reviewed):
                planned = reviewed
            case .planAgain(let question):
                corrected = true
                pendingCheck = question
                continue
            }
            // A completeness round with nothing left to do has nothing new to say.
            if let text = planned.say, !(check == completenessQuestion && planned.steps.isEmpty) {
                say(text)
                // An answer with no steps still counts as what this request did.
                if planned.steps.isEmpty, planned.done {
                    history.append(WalyStepRecord(tool: "say", ok: true, detail: text))
                }
            }
            var replan = !planned.done
            var stopBatch = false
            remember(planned.steps, into: &owed, identity: identity)
            var claimed: Set<Int> = []
            for step in planned.steps {
                if budget.steps >= maxSteps {
                    replan = false
                    break
                }
                guard stillWanted() else { return stop(.cancelled) }
                // A finished screen is not added again when the planner repeats the whole plan.
                if alreadyFinished(step, ran: ran) { continue }
                let index = match(step, in: &owed, claimed: &claimed, identity: identity, updateBrief: false)
                // Failed twice already. A different change still runs; the same one is left and named.
                if owed[index].failures >= 2 {
                    let note = skipped(step, identity: identity)
                    if !history.contains(where: { $0.tool == "say" && $0.detail == note }) {
                        history.append(WalyStepRecord(tool: "say", ok: true, detail: note))
                    }
                    continue
                }
                budget.steps += 1
                switch await perform(step) {
                case .cancelled:
                    return stop(.cancelled)
                case .asked(let question, let answers):
                    history.append(WalyStepRecord(tool: step.tool, ok: true, detail: capped(question, 200)))
                    return stop(.waiting(question: question, answers: answers))
                case .looked(let text):
                    history.append(WalyStepRecord(tool: step.tool, ok: true, detail: capped(text, lookCharacters)))
                    replan = budget.steps < maxSteps && budget.rounds < maxRounds
                    stopBatch = true
                case .failed(let note):
                    owed[index].failures += 1
                    history.append(WalyResultSummary.record(step: step, ok: false, note: noted(note, cap: 500)))
                    replan = budget.steps < maxSteps && budget.rounds < maxRounds
                    stopBatch = true
                case .ok(let note):
                    owed[index].done = true
                    ran.append(step)
                    // Closing a pane can make room for the open that failed.
                    if case .close = step {
                        for i in owed.indices where owed[i].key.hasPrefix("open ") { owed[i].failures = 0 }
                    }
                    history.append(WalyResultSummary.record(step: step, ok: true, note: noted(note, cap: 500)))
                }
                if stopBatch { break }
            }
            if !replan || budget.steps >= maxSteps || budget.rounds >= maxRounds {
                // One check per request, and never a seventh round. A check round does not check again.
                if check == nil, !checked, budget.rounds < maxRounds, budget.steps < maxSteps,
                   needsCompletenessCheck(request: request, tools: history.map(\.tool),
                                          labelled: planned.requestType != nil) {
                    checked = true
                    pendingCheck = completenessQuestion
                    continue
                }
                return stop(.finished)
            }
        }
        return stop(.finished)
    }

    /// What a step acts on. A new plan words the same step differently, so its brief says nothing.
    private static func target(of step: WalyAgentStep, identity: @MainActor (String) -> String) -> String {
        let on = switch step {
        case .open(let pane), .close(let pane): pane.rawValue
        case .focus(let target, let id): "\(target) \(id)"
        case .readDoc(let id), .editDoc(let id, _): id
        case .editScreen(let id, _), .variations(let id, _, _): identity(id)
        case .writeDoc(_, let title), .createScreen(_, let title), .makeBoard(_, let title),
             .designFlow(_, let title, _, _, _): title ?? ""
        case .editElement(let edit): edit.kind.rawValue
        case .draw, .showSite, .ask, .say: ""
        }
        return "\(step.tool) \(on.lowercased())"
    }

    private struct OwedStep {
        var key: String
        var brief: String
        var failures: Int
        var done: Bool
    }

    private static func brief(of step: WalyAgentStep) -> String {
        switch step {
        case .writeDoc(let brief, _), .editDoc(_, let brief), .createScreen(let brief, _),
             .editScreen(_, let brief), .makeBoard(let brief, _), .draw(let brief),
             .designFlow(let brief, _, _, _, _), .variations(_, let brief, _):
            return brief
        case .editElement(let edit):
            return [edit.kind.rawValue, edit.value, edit.snippet?.rawValue, edit.position?.rawValue]
                .compactMap { $0 }.joined(separator: " ")
        default:
            return ""
        }
    }

    /// Steps from this plan that are not already owed. A reworded retry stays the same owed step.
    private static func remember(_ steps: [WalyAgentStep], into owed: inout [OwedStep],
                                 identity: @MainActor (String) -> String) {
        var claimed: Set<Int> = []
        for step in steps {
            _ = match(step, in: &owed, claimed: &claimed, identity: identity, updateBrief: true)
        }
    }

    private static func match(_ step: WalyAgentStep, in owed: inout [OwedStep], claimed: inout Set<Int>,
                              identity: @MainActor (String) -> String, updateBrief: Bool) -> Int {
        let key = target(of: step, identity: identity)
        let brief = brief(of: step)
        if let index = owed.indices.first(where: {
            !claimed.contains($0) && !owed[$0].done && owed[$0].key == key && owed[$0].brief == brief
        }) {
            claimed.insert(index)
            return index
        }
        if let index = owed.indices.first(where: {
            !claimed.contains($0) && !owed[$0].done && owed[$0].key == key
        }) {
            // A reworded retry stays this owed step. After two failures, a new brief is a different change.
            if owed[index].failures >= 2, owed[index].brief != brief {
                // Fall through and record a new owed step.
            } else {
                claimed.insert(index)
                if updateBrief { owed[index].brief = brief }
                return index
            }
        }
        owed.append(OwedStep(key: key, brief: brief, failures: 0, done: false))
        claimed.insert(owed.count - 1)
        return owed.count - 1
    }

    /// True when this exact finished work is already in `ran`. A new brief is a real second request.
    private static func alreadyFinished(_ step: WalyAgentStep, ran: [WalyAgentStep]) -> Bool {
        ran.contains { earlier in
            guard earlier.tool == step.tool else { return false }
            switch (earlier, step) {
            case (.createScreen(let brief, let title), .createScreen(let nextBrief, let nextTitle)),
                 (.writeDoc(let brief, let title), .writeDoc(let nextBrief, let nextTitle)),
                 (.makeBoard(let brief, let title), .makeBoard(let nextBrief, let nextTitle)):
                if let title, let nextTitle, title.lowercased() == nextTitle.lowercased() { return brief == nextBrief }
                return title == nil && nextTitle == nil && brief == nextBrief
            case (.draw(let brief), .draw(let next)):
                return brief == next
            case (.designFlow(let brief, let title, _, _, _), .designFlow(let nextBrief, let nextTitle, _, _, _)):
                return (title ?? "").lowercased() == (nextTitle ?? "").lowercased() && brief == nextBrief
            case (.editScreen(let id, let brief), .editScreen(let nextID, let nextBrief)):
                return id.lowercased() == nextID.lowercased() && brief == nextBrief
            case (.variations(let id, let brief, let count), .variations(let nextID, let nextBrief, let nextCount)):
                return id.lowercased() == nextID.lowercased() && brief == nextBrief && count == nextCount
            default:
                return false
            }
        }
    }

    private static func skipped(_ step: WalyAgentStep, identity: @MainActor (String) -> String) -> String {
        let name = switch step {
        case .editScreen(let id, _), .variations(let id, _, _): identity(id)
        case .createScreen(_, let title), .writeDoc(_, let title), .makeBoard(_, let title),
             .designFlow(_, let title, _, _, _): title ?? "that"
        case .draw: "that drawing"
        default: "that"
        }
        return "I left \(name) as it is after it failed twice."
    }

    private static func noted(_ note: WalyStepNote, cap: Int) -> WalyStepNote {
        WalyStepNote(capped(note.detail, cap), name: note.name, gist: note.gist, focus: note.focus)
    }
}
