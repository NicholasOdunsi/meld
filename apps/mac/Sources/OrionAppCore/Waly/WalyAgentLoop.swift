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
    case ok(String)
    case failed(String)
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
@MainActor
public enum WalyAgentLoop {
    public static let maxRounds = 6
    public static let maxSteps = 12
    /// A looked-up doc is reported back, but not so much of it that the next plan cannot be sent.
    public static let lookCharacters = 12_000

    public static func run(request: String,
                           snapshot: @MainActor () -> String,
                           plan: @MainActor (String, String, [WalyStepRecord]) async -> WalyStepPlan?,
                           perform: @MainActor (WalyAgentStep) async -> WalyStepEffect,
                           say: @MainActor (String) -> Void,
                           stillWanted: @MainActor () -> Bool,
                           history: [WalyStepRecord] = [],
                           budget: WalyAgentBudget = .init()) async -> WalyAgentStop {
        var history = history
        var budget = budget
        while budget.rounds < maxRounds, budget.steps < maxSteps {
            guard stillWanted() else {
                return WalyAgentStop(kind: .cancelled, history: history, budget: budget)
            }
            budget.rounds += 1
            let planned = await plan(request, snapshot(), history)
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
                case .failed(let detail):
                    history.append(WalyStepRecord(tool: step.tool, ok: false, detail: capped(detail, 500)))
                    replan = budget.steps < maxSteps && budget.rounds < maxRounds
                    stopBatch = true
                case .ok(let detail):
                    history.append(WalyStepRecord(tool: step.tool, ok: true, detail: capped(detail, 500)))
                }
                if stopBatch { break }
            }
            if !replan || budget.steps >= maxSteps || budget.rounds >= maxRounds {
                return WalyAgentStop(kind: .finished, history: history, budget: budget)
            }
        }
        return WalyAgentStop(kind: .finished, history: history, budget: budget)
    }
}
