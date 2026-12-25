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

/// The offered button, typed or clicked.
private func chosen(_ title: String) -> [WalyStepRecord] {
    [WalyStepRecord(tool: "ask", ok: true, detail: "Design the checkout?"), WalyAgentLoop.answerRecord(title)]
}
private let built = [WalyStepRecord(tool: "create_screen", ok: true, detail: "Added Pricing to Canvas", name: "Pricing")]
private let checkout = WalyAgentStep.createScreen(brief: "A checkout page", title: "Checkout")
private let newRequest = plan([], done: false, say: "new_request", type: "answer")
private let unchanged = "Okay, I haven't changed anything."
private let nothingElse = "Okay, I haven't done anything else."

/// Plans are given in order. After the last one, and for each nil, the planner gives nothing back.
@MainActor
private func run(_ plans: [WalyStepPlan?], history: [WalyStepRecord] = [], ran: [WalyAgentStep] = [],
                 request: String = "do the first thing, then the second", isReply: Bool = false,
                 effect: (WalyAgentStep) -> WalyStepEffect = { _ in .ok("") }) async -> Outcome {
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
            return effect(step)
        },
        say: { outcome.said.append($0) }, stillWanted: { true }, history: history, ran: ran, isReply: isReply)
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

    @Test(arguments: [newRequest, plan([.say("New_Request.")], type: "answer")])
    func theNewRequestMarkAfterAReplyIsANewRequest(marked: WalyStepPlan) async {
        let outcome = await run([marked, plan([checkout])], history: typed("add a filters screen"))
        #expect(outcome.stop.kind == .newRequest)
        #expect(outcome.performed.isEmpty)
        #expect(outcome.said.isEmpty)
        #expect(outcome.checks.count == 1)
    }

    /// Whatever the planner calls a reply, a plan that does no work ends the request. A second plan
    /// is waiting each time, to build what was declined.
    @Test(arguments: [
        plan([], done: false, type: "answer"),
        plan([], done: false),
        plan([], type: "edit_full"),
        plan([.say("Okay.")], done: false, type: "answer"),
        plan([.say("Okay.")], type: "edit_full"),
        plan([], done: false, type: "create_screen"),
        plan([.open(.canvas)], done: false, type: "answer"),
        plan([], done: false, say: "Okay, leaving it.", type: "answer"),
    ])
    func aPlanWithNoWorkAfterAnAnswerEndsTheRequest(first: WalyStepPlan) async {
        for history in [typed("nah leave it"), chosen("Not now")] {
            for before in [[], built] {
                let outcome = await run([first, plan([checkout]), plan([checkout])], history: before + history,
                                        request: "add pricing, then a checkout")
                #expect(outcome.stop.kind == .finished)
                #expect(outcome.checks.count == 1)
                #expect(!outcome.performed.contains(checkout))
                #expect(!outcome.said.isEmpty)
            }
        }
    }

    @Test(arguments: [[], built])
    func waitingForNothingSaysWhatWasNotDone(before: [WalyStepRecord]) async {
        let outcome = await run([plan([], done: false), plan([checkout])], history: before + typed("not yet"))
        #expect(outcome.said == [before.isEmpty ? unchanged : nothingElse])
        #expect(outcome.stop.history.last?.detail == outcome.said.first)
    }

    /// What it says to a request of its own may be an answer, so it is kept, and followed by the facts.
    @Test(arguments: [true, false])
    func wordsSaidWithNoWorkToANewRequestAreFollowedByWhatWasNotDone(done: Bool) async {
        let outcome = await run([plan([.say("We launch in May.")], done: done, type: "answer"), plan([checkout])],
                                request: "when do we launch?", isReply: true)
        #expect(outcome.said == ["We launch in May. \(unchanged)"])
    }

    /// An answer that leads to no work: the planner may claim to be doing it, so only the facts are said.
    @Test(arguments: [true, false], [typed("the paid one"), chosen("Pro")])
    func aClaimOfWorkThatNeverComesIsNotSaid(done: Bool, history: [WalyStepRecord]) async {
        for before in [[], built] {
            let claim = plan([], done: done, say: "Pro it is, making the checkout now.", type: "answer")
            let outcome = await run([claim, plan([checkout])], history: before + history)
            #expect(outcome.said == [before.isEmpty ? unchanged : nothingElse])
            #expect(outcome.stop.history.last?.detail == outcome.said.first)
            #expect(outcome.performed.isEmpty)
        }
    }

    @Test func whatWasReadAfterAnAnswerIsStillTold() async {
        let outcome = await run([plan([.readDoc(id: "plan")], done: false),
                                 plan([.say("It says May.")], type: "answer")],
                                history: chosen("The plan"), effect: { _ in .looked("Launch in May.") })
        #expect(outcome.said == ["It says May. \(unchanged)"])
    }

    /// The planner often puts the same words in `say` and in a say step, or says the app's line itself.
    @Test(arguments: [
        (plan([.say("Leaving it.")], say: "Leaving it.", type: "answer"), built, "Leaving it. \(nothingElse)"),
        (plan([.open(.canvas), .say("Here it is.")], say: "Here it is."), [], "Here it is."),
        (plan([.say("I haven't changed anything.")], done: false, type: "answer"), [],
         "I haven't changed anything."),
    ])
    func nothingIsSaidTwice(first: WalyStepPlan, before: [WalyStepRecord], line: String) async {
        let outcome = await run([first], history: before, isReply: true)
        #expect(outcome.said == [line])
        #expect(outcome.stop.history.filter { $0.tool == "say" }.map(\.detail) == [line])
    }

    /// It did what was said yes to, so there is nothing to own up to.
    @Test func aPaneOpenedOnAYesIsNotCalledNothing() async {
        let outcome = await run([plan([.open(.browser)]), plan([checkout])], history: chosen("Yes"))
        #expect(outcome.performed == [.open(.browser)])
        #expect(outcome.said.isEmpty)
        #expect(outcome.checks.count == 1)
    }

    @Test func aRepeatOfFinishedWorkThatIsNotWantedEndsTheRequest() async {
        let outcome = await run([plan([pricing], done: false), plan([]), plan([checkout])],
                                history: built + typed("nah leave it"), ran: [pricing])
        #expect(outcome.stop.kind == .finished)
        #expect(outcome.checks.count == 2)
        #expect(outcome.performed.isEmpty)
        #expect(outcome.said == [nothingElse])
    }

    @Test func noAnswerAboutARepeatThatIsAllThereIsKeepsTheQuestion() async {
        let outcome = await run([plan([pricing]), nil, plan([checkout])], history: typed("again"), ran: [pricing])
        #expect(outcome.stop.kind == .answerUnplanned)
        #expect(outcome.performed.isEmpty)
    }

    @Test(arguments: [true, false])
    func aLookAfterAnAnswerAndThenNothingKeepsTheQuestion(readWorked: Bool) async {
        let outcome = await run([plan([.readDoc(id: "plan")], done: false)], history: typed("the paid one"),
                                effect: { _ in readWorked ? .looked("The plan") : .failed("Unknown doc") })
        #expect(outcome.stop.kind == .answerUnplanned)
    }

    @Test func aLookAfterAnAnswerStillLeadsToTheWork() async {
        let outcome = await run([plan([.readDoc(id: "plan")], done: false), plan([checkout]), plan([])],
                                history: typed("the paid one"), effect: { .looked($0.tool) })
        #expect(outcome.performed == [.readDoc(id: "plan"), checkout])
    }

    @Test func aLookThenTalkAfterAnAnswerAsksForNothingMore() async {
        let outcome = await run([plan([.readDoc(id: "plan")], done: false), plan([], type: "edit_full"), plan([checkout])],
                                history: typed("leave it"), effect: { _ in .looked("The plan") })
        #expect(outcome.checks.count == 2)
        #expect(outcome.performed == [.readDoc(id: "plan")])
        // The review of a plan that only calls itself work already says so.
        #expect(outcome.said == ["I haven't changed anything."])
    }

    @Test func aFailedFirstStepAfterAnAnswerIsStillPlannedAgain() async {
        let outcome = await run([plan([.open(.canvas), checkout]), plan([checkout]), plan([])], history: typed("yes please"),
                                effect: { $0 == .open(.canvas) ? .failed("Close a pane") : .ok("") })
        #expect(outcome.performed == [.open(.canvas), checkout])
    }

    @Test func workLeftWhenThePlannerStopsAnsweringIsSaid() async {
        let outcome = await run([plan([pricing], done: false), nil], history: typed("the paid one"))
        #expect(outcome.said == ["I couldn't plan the rest, so it isn't done."])
        #expect(outcome.stop.history.last?.detail == outcome.said.first)
    }

    /// The planner called its plan complete, then needed another round for the look beside the work.
    @Test(arguments: [true, false])
    func workBesideALookIsSaidToBeLeftWhenNoPlanFollows(readWorked: Bool) async {
        let outcome = await run([plan([pricing, .readDoc(id: "plan")]), nil], history: typed("the paid one"),
                                effect: { $0 == pricing ? .ok("") : readWorked ? .looked("The plan") : .failed("Unknown doc") })
        #expect(outcome.performed == [pricing, .readDoc(id: "plan")])
        #expect(outcome.said == ["I couldn't plan the rest, so it isn't done."])
    }

    @Test func theCheckAfterAReplyLeavesOutWhatWasDeclined() async {
        let outcome = await run([plan([pricing], done: false), plan([]), plan([])], history: typed("pricing only, no checkout"))
        #expect(outcome.checks.last == WalyAgentLoop.completenessAfterReply)
        #expect(WalyAgentLoop.completenessAfterReply.utf16.count <= 500)
    }

    /// Words that turned out to be a request of their own are still words typed to a question.
    @Test(arguments: [plan([], type: "edit_full"), plan([], done: false), plan([.say("Okay.")], type: "answer")])
    func aRequestMadeByAReplyIsNotAskedForMoreWhenItsPlanDoesNoWork(first: WalyStepPlan) async {
        let outcome = await run([first, plan([checkout]), plan([checkout])], request: "nah leave it", isReply: true)
        #expect(outcome.checks.count == 1)
        #expect(outcome.performed.isEmpty)
        #expect(!outcome.said.isEmpty)
    }

    @Test(arguments: [[], [plan([.readDoc(id: "plan")], done: false)]])
    func aRequestMadeByAReplyThatCannotBePlannedIsNotHandedOn(plans: [WalyStepPlan]) async {
        let outcome = await run(plans, request: "nah leave it", isReply: true, effect: { _ in .looked("The plan") })
        #expect(outcome.stop.kind == .answerUnplanned)
    }

    @Test func aRequestMadeByAReplyStillDoesItsWorkAndIsChecked() async {
        let outcome = await run([plan([pricing]), plan([checkout])], isReply: true)
        #expect(outcome.performed == [pricing, checkout])
        #expect(outcome.checks == [nil, WalyAgentLoop.completenessQuestion])
    }

    /// Only the first plan after a reply can mean something by the mark. It is shown in none.
    @Test(arguments: [
        ([plan([pricing, .say("new_request")])], chosen("Pro")),
        ([plan([.say("New_Request.")], say: "new_request", type: "answer")], []),
        ([plan([.readDoc(id: "plan")], done: false), plan([.say("new_request")], type: "answer")], typed("the plan")),
        ([plan([.readDoc(id: "plan")], done: false), plan([pricing, .say("new_request")])], chosen("Pro")),
    ])
    func theMarkIsNeverSaid(plans: [WalyStepPlan], history: [WalyStepRecord]) async {
        let outcome = await run(plans, history: history) { step in
            switch step {
            case .readDoc: .looked("The plan")
            case .say(let text): .ok(WalyStepNote(text))
            default: .ok("")
            }
        }
        #expect(!(outcome.said + outcome.stop.history.map(\.detail)).contains { $0.lowercased().contains("new_request") })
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
        #expect(outcome.said.contains { $0.contains("I left the original Login as it is.") } == !wanted)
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
