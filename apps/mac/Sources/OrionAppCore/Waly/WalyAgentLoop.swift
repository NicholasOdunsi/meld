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

    public init(kind: Kind, history: [WalyStepRecord], budget: WalyAgentBudget) {
        self.kind = kind
        self.history = history
        self.budget = budget
    }
}

/// Plans, runs the steps, and plans again only after a look, a failure, or `done: false`.
/// Before it finishes, one extra round asks whether every part of the request was done.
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

    /// A single-part request that already has a content step skips the extra round.
    public static func needsCompletenessCheck(request: String, tools: [String]) -> Bool {
        if !hasSeveralParts(request), tools.contains(where: { contentTools.contains($0) }) {
            return false
        }
        return true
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
                           budget: WalyAgentBudget = .init()) async -> WalyAgentStop {
        var history = history
        var budget = budget
        var checked = false
        var pendingCheck: String?
        while budget.rounds < maxRounds, budget.steps < maxSteps {
            guard stillWanted() else {
                return WalyAgentStop(kind: .cancelled, history: history, budget: budget)
            }
            budget.rounds += 1
            let check = pendingCheck
            pendingCheck = nil
            let planned = await plan(request, snapshot(), history, check)
            guard stillWanted() else {
                return WalyAgentStop(kind: .cancelled, history: history, budget: budget)
            }
            guard let planned else {
                let kind: WalyAgentStop.Kind = history.isEmpty && budget.steps == 0 ? .taskFailed : .finished
                return WalyAgentStop(kind: kind, history: history, budget: budget)
            }
            if let text = planned.say { say(text) }
            var replan = !planned.done
            var stopBatch = false
            for step in planned.steps {
                if budget.steps >= maxSteps {
                    replan = false
                    break
                }
                guard stillWanted() else {
                    return WalyAgentStop(kind: .cancelled, history: history, budget: budget)
                }
                budget.steps += 1
                switch await perform(step) {
                case .cancelled:
                    return WalyAgentStop(kind: .cancelled, history: history, budget: budget)
                case .asked(let question, let answers):
                    history.append(WalyStepRecord(tool: step.tool, ok: true, detail: capped(question, 200)))
                    return WalyAgentStop(kind: .waiting(question: question, answers: answers), history: history, budget: budget)
                case .looked(let text):
                    history.append(WalyStepRecord(tool: step.tool, ok: true, detail: capped(text, lookCharacters)))
                    replan = budget.steps < maxSteps && budget.rounds < maxRounds
                    stopBatch = true
                case .failed(let note):
                    history.append(WalyResultSummary.record(step: step, ok: false, note: noted(note, cap: 500)))
                    replan = budget.steps < maxSteps && budget.rounds < maxRounds
                    stopBatch = true
                case .ok(let note):
                    history.append(WalyResultSummary.record(step: step, ok: true, note: noted(note, cap: 500)))
                }
                if stopBatch { break }
            }
            if !replan || budget.steps >= maxSteps || budget.rounds >= maxRounds {
                // One check per request, and never a seventh round. A check round does not check again.
                if check == nil, !checked, budget.rounds < maxRounds, budget.steps < maxSteps,
                   needsCompletenessCheck(request: request, tools: history.map(\.tool)) {
                    checked = true
                    pendingCheck = completenessQuestion
                    continue
                }
                return WalyAgentStop(kind: .finished, history: history, budget: budget)
            }
        }
        return WalyAgentStop(kind: .finished, history: history, budget: budget)
    }

    private static func noted(_ note: WalyStepNote, cap: Int) -> WalyStepNote {
        WalyStepNote(capped(note.detail, cap), name: note.name, gist: note.gist, focus: note.focus)
    }
}
