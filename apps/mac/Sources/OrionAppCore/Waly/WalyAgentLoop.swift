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
        /// The owner's words were not about the question: send them as a request of their own.
        case newRequest
        /// The planner gave nothing back for the owner's answer, clicked, typed or spoken, or for the
        /// request their words turned into. Nothing changed.
        case answerUnplanned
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
    /// The same check once the owner has replied in their own words.
    public static let completenessAfterReply = completenessQuestion + " What the owner declined in any reply is not missing."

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

    private nonisolated static let answerPrefix = "Owner answered: "
    private nonisolated static let replyPrefix = "The owner replied to your question in their own words"

    /// Sent in `check` with the first plan after a typed or spoken reply. The web app allows 500 characters.
    public static let replyQuestion = "The last history line is the owner's reply to your question. Decide what it means. A bare refusal (no, nah, leave it, stop) or putting it off (not yet, later) ends the whole request, whatever you asked, even about a detail: no change, done=true. An answer or changed answer: plan all still owed, changed as it says. A question about your choices: answer, ask again, change nothing. Any other task or question is new: don't answer it here; say exactly new_request, no steps, requestType answer."

    /// How the planner says a reply is a request of its own, as `replyQuestion` asks. A plan that is
    /// only empty is not taken to mean that: a refusal looks the same.
    private nonisolated static let newRequestMark = "new_request"

    private static func isMark(_ text: String) -> Bool {
        text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .!\"'“”")) == newRequestMark
    }

    private static func marksNewRequest(_ plan: WalyStepPlan) -> Bool {
        var words = plan.say.map { [$0] } ?? []
        for step in plan.steps {
            guard case .say(let text) = step else { return false }
            words.append(text)
        }
        return !words.isEmpty && words.allSatisfy(isMark)
    }

    /// The plan's words as one line, so none of them is said twice.
    private static func saidOnce(_ plan: WalyStepPlan, ownLinesOnly: Bool) -> WalyStepPlan {
        var parts = plan.say.map { [$0] } ?? []
        for case .say(let text) in plan.steps where !parts.contains(text) { parts.append(text) }
        if ownLinesOnly { parts.removeAll { !WalyPlanReview.isOwnLine($0) } }
        var plan = plan
        plan.steps.removeAll { $0.tool == "say" }
        plan.say = parts.isEmpty ? nil : parts.joined(separator: " ")
        return plan
    }

    /// Adds the app's line to the plan's words, unless they already say it.
    private static func adding(_ line: String, to plan: WalyStepPlan) -> WalyStepPlan {
        var plan = plan
        guard let words = plan.say else {
            plan.say = line
            return plan
        }
        if !words.contains(line), !words.contains(WalyPlanReview.nothingChanged) {
            plan.say = "\(words) \(line)"
        }
        return plan
    }

    /// The history line for words typed or spoken while the question was showing. The planner reads
    /// what they mean; the app does not.
    public nonisolated static func replyRecord(_ reply: String, question: String, offered: [String]) -> WalyStepRecord {
        let choices = zip("ABCDEFGH", offered).map { "\($0)) “\($1)”" }.joined(separator: ", ")
        let detail = "\(replyPrefix): “\(capped(reply, 4_000))”. Your question was “\(capped(question, 200))”"
            + (choices.isEmpty ? "." : ", offering \(choices).")
        return WalyStepRecord(tool: "ask", ok: true, detail: detail)
    }

    /// The offered answer the reply names, word for word or by its letter (A is the first). Anything
    /// else, and anything that could mean two answers, is for the planner.
    public nonisolated static func offeredAnswer(_ reply: String, in offered: [String]) -> Int? {
        func spaced(_ text: String) -> String {
            text.lowercased().replacingOccurrences(of: "’", with: "'")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        // Only the marks that end or quote a sentence. "C#", "A-" and "5%" keep theirs.
        func bare(_ text: String) -> String {
            spaced(text).trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:…\"'“”‘()[] "))
        }
        for form in [spaced, bare] {
            let said = form(reply)
            guard !said.isEmpty else { continue }
            let named = offered.indices.filter { form(offered[$0]) == said }
            if !named.isEmpty { return named.count == 1 ? named[0] : nil }
        }
        let said = bare(reply)
        guard said.count == 1, let letter = said.first?.asciiValue, (97...122).contains(letter) else { return nil }
        // "B" beside "Plan B" may mean that answer, not the second button. A small "a" is only the article.
        let inAnAnswer = offered.contains { title in
            title.split { !$0.isLetter && !$0.isNumber }.contains { $0 != "a" && $0.lowercased() == said }
        }
        let index = Int(letter) - 97
        return !inAnAnswer && offered.indices.contains(index) ? index : nil
    }

    /// A history line that holds what the owner said to a question.
    nonisolated static func isOwnersWords(_ record: WalyStepRecord) -> Bool {
        record.tool == "ask" && (record.detail.hasPrefix(answerPrefix) || record.detail.hasPrefix(replyPrefix))
    }

    /// The history line for the button the owner pressed.
    public nonisolated static func answerRecord(_ answer: String) -> WalyStepRecord {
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
                           identity: @MainActor (String) -> String = { $0.lowercased() },
                           isReply: Bool = false) async -> WalyAgentStop {
        var history = history
        var budget = budget
        var checked = false
        var corrected = false
        var pendingCheck: String?
        var ran = earlier
        var owed: [OwedStep] = []
        // The owner has just answered: with a button, or in their own words.
        let replied = history.last.map { $0.tool == "ask" && $0.detail.hasPrefix(replyPrefix) } ?? false
        let answered = replied || history.last.map { $0.tool == "ask" && $0.detail.hasPrefix(answerPrefix) } ?? false
        // True until the first plan after that answer is accepted.
        var fresh = answered
        // The plan held back while the planner is asked about work it planned again.
        var held: WalyStepPlan?
        var again = Repeats()
        // The request follows something the owner said to a question, which may have been a no. Until
        // a plan has a change in it, one with no work ends the request and nothing more is asked for.
        let mayBeNo = answered || isReply
        var changing = false
        // How much of the history came with the request.
        let carried = history.count
        // There was more to plan after the last one.
        var unfinished = false
        if replied { pendingCheck = replyQuestion }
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
            let answer = await plan(request, project, WalyStepInstruction.sendable(history), check)
            guard stillWanted() else { return stop(.cancelled) }
            var planned: WalyStepPlan
            var unconfirmed = false
            if let first = held {
                // That round only says which of the repeats the owner wants. The plan itself stands.
                held = nil
                planned = first
                unconfirmed = answer == nil
                again = again.confirmed(by: answer?.steps ?? [], in: &planned, ran: earlier, identity: identity)
            } else {
                guard let answer else {
                    // A look or a pane is not the rest of the work. And words that may be a no are
                    // never handed on to anything else to try.
                    if mayBeNo, !changing { return stop(.answerUnplanned) }
                    if mayBeNo, unfinished {
                        let line = "I couldn't plan the rest, so it isn't done."
                        say(line)
                        history.append(WalyStepRecord(tool: "say", ok: true, detail: line))
                    }
                    return stop(history.isEmpty && budget.steps == 0 ? .taskFailed : .finished)
                }
                planned = answer
                if replied, fresh, marksNewRequest(planned) { return stop(.newRequest) }
                // Anywhere else the mark means nothing, and it is never shown.
                if let text = planned.say, isMark(text) { planned.say = nil }
                planned.steps.removeAll { if case .say(let text) = $0 { isMark(text) } else { false } }
                // "Add another one" asks for finished work again. The planner had the answer, so ask it.
                if fresh, budget.rounds < maxRounds {
                    again = repeats(in: planned, snapshot: project, ran: earlier, circled: circled, identity: identity)
                    if !again.isEmpty {
                        held = planned
                        pendingCheck = again.question
                        continue
                    }
                }
            }
            switch WalyPlanReview.review(planned, snapshot: project, history: history, ran: ran, circled: circled,
                                         identity: identity,
                                         mayRetry: !mayBeNo && !corrected && budget.rounds < maxRounds,
                                         mayEdit: again.originals) {
            case .run(let reviewed):
                planned = reviewed
            case .planAgain(let question):
                corrected = true
                pendingCheck = question
                continue
            }
            func wants(_ step: WalyAgentStep) -> Bool {
                !alreadyFinished(step, ran: ran) || again.steps.contains { alreadyFinished(step, ran: [$0]) }
            }
            changing = changing || planned.steps.contains { WalyAgentStep.changeTools.contains($0.tool) && wants($0) }
            // A question waits for the owner, and a look leads to the plan that says what is to be done.
            let idle = mayBeNo && !changing && !planned.steps.contains { $0.tool == "ask" || $0.tool == "read_doc" }
            if idle {
                // Nothing to wait for and nothing to do, and the confirmation that could add some never came.
                if unconfirmed, answered { return stop(.answerUnplanned) }
                let movedPanes = planned.steps.contains { ["open", "close", "focus"].contains($0.tool) }
                let any = history.contains { $0.ok && WalyAgentStep.changeTools.contains($0.tool) }
                // What was read for the answer and led to no work is still to be told.
                let told = !any && history.dropFirst(carried).contains { $0.ok && $0.tool == "read_doc" }
                // Nothing is being done about the answer, so the planner's own words may claim otherwise.
                planned = saidOnce(planned, ownLinesOnly: answered && !movedPanes && !told)
                if !movedPanes || !planned.done {
                    planned = adding(any ? "Okay, I haven't done anything else." : "Okay, I haven't changed anything.",
                                     to: planned)
                    planned.done = true
                }
            }
            fresh = false
            // A completeness round with nothing left to do has nothing new to say.
            let checking = check == completenessQuestion || check == completenessAfterReply
            if let text = planned.say, !(checking && planned.steps.isEmpty) {
                say(text)
                // An answer with no steps still counts as what this request did.
                if planned.done, planned.steps.isEmpty || idle {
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
                if alreadyFinished(step, ran: ran) {
                    guard let index = again.steps.firstIndex(where: { alreadyFinished(step, ran: [$0]) }) else { continue }
                    again.steps.remove(at: index)
                }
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
            // Work beside a look, or a failed step, needs another plan even when this one called itself done.
            unfinished = replan
            if idle { return stop(.finished) }
            if !replan || budget.steps >= maxSteps || budget.rounds >= maxRounds {
                // One check per request, and never a seventh round. A check round does not check again.
                if check == nil, !checked, budget.rounds < maxRounds, budget.steps < maxSteps,
                   needsCompletenessCheck(request: request, tools: history.map(\.tool),
                                          labelled: planned.requestType != nil) {
                    checked = true
                    pendingCheck = replied ? completenessAfterReply : completenessQuestion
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
            // A reworded retry stays this owed step, including after two failures.
            claimed.insert(index)
            if updateBrief { owed[index].brief = brief }
            return index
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

    /// Finished work, and originals of options, that a plan would run again or change. Each is left
    /// out unless the planner, asked about it, says the owner's answer wants it.
    private struct Repeats {
        /// Where each one sits in the plan.
        var indices: [Int] = []
        var names: [String] = []
        /// Finished steps the owner does want again, and originals they do want changed.
        var steps: [WalyAgentStep] = []
        var originals: Set<String> = []
        /// Screens with options from before the question.
        var protected: Set<String> = []
        var circled: [String] = []
        var isEmpty: Bool { indices.isEmpty }
        var question: String {
            "Your plan has steps that repeat finished work, or change a screen you made options of: \(capped(names.joined(separator: ", "), 150)). The owner's last answer decides. Return only those of these steps that the answer asks for, again or on the original. If it asks for none, return no steps."
        }

        func edited(by step: WalyAgentStep, identity: (String) -> String) -> [String] {
            switch step {
            case .editScreen(let id, _) where protected.contains(identity(id)): [identity(id)]
            case .editElement: circled.map(identity).filter(protected.contains)
            default: []
            }
        }

        @MainActor
        func confirmed(by answer: [WalyAgentStep], in plan: inout WalyStepPlan, ran: [WalyAgentStep],
                       identity: @MainActor (String) -> String) -> Repeats {
            var kept = self
            var offered = answer
            for index in indices {
                let step = plan.steps[index]
                // The same step, or the same kind of step on the same thing, or newly worded work.
                let match = offered.firstIndex(of: step) ?? offered.firstIndex { other in
                    guard other.tool == step.tool else { return false }
                    return switch (step, other) {
                    case (.editScreen(let id, _), .editScreen(let next, _)),
                         (.variations(let id, _, _), .variations(let next, _, _)): identity(id) == identity(next)
                    default: !plan.steps.contains(other)
                    }
                }
                guard let match else { continue }
                let wanted = offered.remove(at: match)
                plan.steps[index] = wanted
                if WalyAgentLoop.alreadyFinished(wanted, ran: ran) { kept.steps.append(wanted) }
                kept.originals.formUnion(edited(by: wanted, identity: identity))
            }
            return kept
        }
    }

    private static func repeats(in plan: WalyStepPlan, snapshot: String, ran: [WalyAgentStep], circled: [String],
                                identity: @MainActor (String) -> String) -> Repeats {
        var found = Repeats()
        found.circled = circled
        for case .variations(let id, _, _) in ran { found.protected.insert(identity(id)) }
        let screens = Dictionary(WalyPlanReview.screenNames(in: snapshot).map { (identity($0.key), $0.value) }) { first, _ in first }
        func screen(_ id: String) -> String { screens[identity(id)] ?? id }
        for (index, step) in plan.steps.enumerated() {
            let edited = found.edited(by: step, identity: identity)
            guard alreadyFinished(step, ran: ran) || !edited.isEmpty else { continue }
            found.indices.append(index)
            let target: String = switch step {
            case .editScreen(let id, _), .variations(let id, _, _): screen(id)
            case .createScreen(let brief, let title), .writeDoc(let brief, let title),
                 .makeBoard(let brief, let title), .designFlow(let brief, let title, _, _, _):
                title ?? WalyResultSummary.gist(brief)
            case .draw(let brief): WalyResultSummary.gist(brief)
            default: edited.first.map(screen) ?? "that"
            }
            let name = "\(step.tool) “\(target)”"
            if !found.names.contains(name) { found.names.append(name) }
        }
        return found
    }

    private static func skipped(_ step: WalyAgentStep, identity: @MainActor (String) -> String) -> String {
        let name = switch step {
        case .editScreen(let id, _), .variations(let id, _, _): identity(id)
        case .createScreen(_, let title), .writeDoc(_, let title), .makeBoard(_, let title),
             .designFlow(_, let title, _, _, _): title ?? "that"
        case .draw: "that drawing"
        default: "that"
        }
        let change = brief(of: step)
        let named = change.isEmpty ? name : WalyResultSummary.gist(change)
        return "I left \(named) as it is after it failed twice."
    }

    private static func noted(_ note: WalyStepNote, cap: Int) -> WalyStepNote {
        WalyStepNote(capped(note.detail, cap), name: note.name, gist: note.gist, focus: note.focus)
    }
}
