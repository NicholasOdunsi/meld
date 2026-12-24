import Foundation
import Testing
@testable import OrionAppCore

private func edit(_ id: String) -> WalyAgentStep { .editScreen(id: id, brief: "Make it dark.") }
private let options = WalyAgentStep.variations(id: "login", brief: "Three options.", count: 3)
private let pricing = WalyAgentStep.createScreen(brief: "A pricing page", title: "Pricing")
private let project = "Screen login: Login (mobile)"

private func plan(_ steps: [WalyAgentStep], done: Bool = true, say: String? = nil, type: String? = nil) -> WalyStepPlan {
    WalyStepPlan(say: say, steps: steps, done: done, requestType: type)
}

private let click = [WalyStepRecord(tool: "ask", ok: true, detail: "Change it too?"),
                     WalyAgentLoop.answerRecord("Change the original too")]
private func typed(_ words: String) -> [WalyStepRecord] {
    [WalyStepRecord(tool: "ask", ok: true, detail: "Which plan?"),
     WalyAgentLoop.replyRecord(words, question: "Which plan?", offered: ["Free", "Pro"])]
}

@MainActor
private struct Outcome {
    var stop = WalyAgentStop(kind: .finished, history: [], budget: .init())
    var performed: [WalyAgentStep] = []
    var said: [String] = []
    var checks: [String?] = []
}

/// Plans are given in order. After the last one the planner gives nothing back.
@MainActor
private func run(_ plans: [WalyStepPlan], history: [WalyStepRecord] = [], ran: [WalyAgentStep] = [],
                 request: String = "do the first thing, then the second") async -> Outcome {
    var outcome = Outcome()
    var waiting = plans
    outcome.stop = await WalyAgentLoop.run(
        request: request, snapshot: { project },
        plan: { _, _, _, check in
            outcome.checks.append(check)
            return waiting.isEmpty ? nil : waiting.removeFirst()
        },
        perform: { step in
            if case .say(let text) = step { outcome.said.append(text) } else { outcome.performed.append(step) }
            return .ok("")
        },
        say: { outcome.said.append($0) }, stillWanted: { true }, history: history, ran: ran)
    return outcome
}

@MainActor
struct WalyOwnerReplyTests {
    @Test(arguments: [("Pro", 1), ("pro!", 1), (" B ", 1), ("b.", 1), ("a", 0), ("Change the original too", 2)])
    func anOfferedAnswerIsRecognisedByItsWordsOrLetter(words: String, index: Int) {
        #expect(WalyAgentLoop.offeredAnswer(words, in: ["Free", "Pro", "Change the original too"]) == index)
    }

    @Test(arguments: [
        (["Plan B", "Plan A"], "Plan B", 0), (["C", "C#"], "C#", 1), (["C", "C#"], "c", 0), (["A", "A-"], "A-", 1),
        (["5%", "5"], "5", 1), (["5%", "5"], "5%.", 0), (["Yes!", "No"], "yes", 0), (["C#", "Swift"], "c#.", 0),
        (["Design a screen", "Just answer"], "a", 0), (["Use O"], "a", 0),
    ])
    func theAnswerGivenWordForWordComesBeforeLettersAndPunctuation(offered: [String], words: String, index: Int) {
        #expect(WalyAgentLoop.offeredAnswer(words, in: offered) == index)
    }

    /// A letter that is also part of an answer could mean either, so the planner reads it.
    @Test(arguments: [
        (["Plan B", "Plan A"], "B"), (["Vitamin C", "Vitamin D", "Vitamin A"], "C"), (["C#", "Swift"], "C"),
        (["A-", "B"], "a"), (["Yes?", "Yes!"], "yes"),
    ])
    func anAmbiguousReplyIsForThePlanner(offered: [String], words: String) {
        #expect(WalyAgentLoop.offeredAnswer(words, in: offered) == nil)
    }

    private static func row(_ tool: String, _ detail: String, ok: Bool = true) -> WalyStepRecord {
        WalyStepRecord(tool: tool, ok: ok, detail: detail)
    }

    @Test func theSentHistoryKeepsWorkAndTheOwnersWordsBeforeTalk() {
        var history = [Self.row("create_screen", "Added Pricing to Canvas")]
        for index in 0..<8 {
            history += [Self.row("say", "Answer \(index)"), Self.row("ask", "Which plan?"),
                        WalyAgentLoop.replyRecord("reply \(index)", question: "Which plan?", offered: ["Free"])]
        }
        let sent = WalyStepInstruction.sendable(history)
        #expect(sent.count <= WalyStepInstruction.maxHistory)
        #expect(sent.first == history.first)
        #expect(sent.last == history.last)
        #expect(sent.filter { $0.detail.contains("in their own words") }.count == 8)
    }

    @Test func aHistoryOfOnlyWorkDropsTheOldestAndKeepsTheLatestWords() {
        let history = (0..<12).map { Self.row("create_screen", "Screen \($0)") }
            + [WalyAgentLoop.answerRecord("Yes")]
        let sent = WalyStepInstruction.sendable(history)
        #expect(sent == Array(history.dropFirst()))
    }

    @Test func aShortHistoryIsSentAsItIs() {
        let history = [Self.row("say", "Hello"), Self.row("ask", "Which?"), WalyAgentLoop.answerRecord("Pro")]
        #expect(WalyStepInstruction.sendable(history) == history)
    }

    @Test(arguments: ["", "?", "d", "the pro one", "No, make it blue instead", "Pro please", "BB"])
    func anythingElseIsForThePlanner(words: String) {
        #expect(WalyAgentLoop.offeredAnswer(words, in: ["Yes", "No", "Pro"]) == nil)
    }

    @Test func theCheckFitsWhatTheWebAppAccepts() {
        #expect(WalyAgentLoop.replyQuestion.utf16.count <= 500)
    }

    @Test func aLongReplyIsKeptWithinTheRequestLimits() {
        let record = WalyAgentLoop.replyRecord(String(repeating: "a", count: 9_000), question: "Which?", offered: [])
        #expect(record.detail.utf16.count < 4_600)
        #expect(record.detail.contains("Which?"))
    }

    @Test func theFirstPlanAfterAReplyIsAskedWhatTheReplyMeans() async {
        let outcome = await run([plan([pricing]), plan([])], history: typed("the paid one"))
        #expect(outcome.checks.first == WalyAgentLoop.replyQuestion)
        #expect(outcome.performed == [pricing])
    }

    @Test func noStepsAndNotDoneAfterAReplyIsANewRequest() async {
        let outcome = await run([plan([], done: false, type: "answer")], history: typed("add a filters screen"))
        #expect(outcome.stop.kind == .newRequest)
        #expect(outcome.performed.isEmpty)
    }

    @Test func theSameShapeWithoutAReplyIsNotANewRequest() async {
        let outcome = await run([plan([], done: false), plan([pricing])])
        #expect(outcome.stop.kind == .finished)
        #expect(outcome.performed == [pricing])
    }

    @Test func aDeclineIsNotFollowedByACompletenessRound() async {
        let outcome = await run([plan([], type: "answer"), plan([pricing])], history: typed("leave it"))
        #expect(outcome.checks.count == 1)
        #expect(outcome.performed.isEmpty)
        #expect(outcome.said == ["Okay, I haven't changed anything."])
    }

    @Test(arguments: [typed("the paid one"), click])
    func noPlanAfterAnAnswerIsReportedSoTheQuestionCanStay(history: [WalyStepRecord]) async {
        let outcome = await run([], history: history)
        #expect(outcome.stop.kind == .answerUnplanned)
    }

    @Test(arguments: [true, false])
    func theOriginalIsChangedOnlyWhenThePlannerSaysTheAnswerAsksForIt(wanted: Bool) async {
        let outcome = await run([plan([edit("login")]), plan(wanted ? [edit("login")] : []), plan([])],
                                history: click, ran: [options])
        #expect(outcome.performed == (wanted ? [edit("login")] : []))
        #expect(outcome.checks[1]?.contains("edit_screen “Login”") == true)
        #expect((outcome.checks[1]?.utf16.count ?? 0) <= 500)
        #expect(outcome.said.contains("I left the original Login as it is.") == !wanted)
    }

    @Test func anotherOneMayBeWordedAnew() async {
        let second = WalyAgentStep.createScreen(brief: "A second pricing page", title: "Pricing 2")
        let outcome = await run([plan([pricing]), plan([second]), plan([])], history: click, ran: [pricing])
        #expect(outcome.performed == [second])
    }

    @Test func theAnswerAboutARepeatDoesNotReplaceTheRestOfThePlan() async {
        let checkout = WalyAgentStep.createScreen(brief: "A checkout page", title: "Checkout")
        let outcome = await run([plan([pricing, checkout]), plan([checkout]), plan([])], history: click, ran: [pricing])
        #expect(outcome.performed == [checkout])
    }

    @Test func oneYesRunsOneRepeat() async {
        let outcome = await run([plan([pricing], done: false), plan([pricing]), plan([pricing]), plan([])],
                                history: click, ran: [pricing])
        #expect(outcome.performed == [pricing])
    }

    @Test func nothingIsAskedAboutRepeatsWithoutAnAnswer() async {
        let outcome = await run([plan([pricing], done: false), plan([pricing])], request: "add pricing")
        #expect(outcome.performed == [pricing])
        #expect(outcome.checks == [nil, nil])
    }
}
