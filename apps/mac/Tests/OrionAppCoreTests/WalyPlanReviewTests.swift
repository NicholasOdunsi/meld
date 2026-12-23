import Foundation
import Testing
@testable import OrionAppCore

private let project = """
Project: Trailmate
Open panes: Canvas (focused).
Doc 5b0c: Trailmate plan
Screen welcome: Welcome (mobile) in Onboarding
Screen home: Home (mobile) in Onboarding
Screen login: Login (mobile)
Screen profile: Profile (mobile)
Screen settings: Settings (mobile)
"""

private let screens = ["welcome", "home", "login", "profile", "settings"]

private func plan(_ steps: WalyAgentStep..., say: String? = nil, type: String = "edit_scoped", done: Bool = true) -> WalyStepPlan {
    WalyStepPlan(say: say, steps: steps, done: done, requestType: type)
}

private func edit(_ id: String) -> WalyAgentStep { .editScreen(id: id, brief: "Make it dark.") }
/// What the completeness check is answered with when nothing is missing.
private let nothingLeft = WalyStepPlan(say: nil, steps: [], done: true, requestType: "edit_scoped")
private func options(_ id: String) -> WalyAgentStep { .variations(id: id, brief: "Two options.", count: 2) }
private let green = WalyAgentStep.editElement(.init(kind: .color, value: "#00ff00", snippet: nil, position: nil))
private let notifications = WalyAgentStep.createScreen(brief: "Alerts.", title: "Notifications")

/// What one request led to when the planner answers with `plans`, the last one repeating.
private struct Outcome {
    /// Every line spoken, from a plan or a say step.
    var said: [String] = []
    /// Every step other than talk that was carried out, including ones that failed.
    var performed: [WalyAgentStep] = []
    /// The `check` sent with each planning call.
    var checks: [String?] = []
    var stop = WalyAgentStop(kind: .finished, history: [], budget: .init())
    var result: String? { WalyResultSummary.message(for: stop.history)?.text }
}

@MainActor
private func run(_ request: String = "do it", _ plans: [WalyStepPlan], history: [WalyStepRecord] = [],
                 ran: [WalyAgentStep] = [], circled: [String] = [], identity: [String: String] = [:],
                 fail: @escaping @MainActor (WalyAgentStep, Int) -> Bool = { _, _ in false }) async -> Outcome {
    var outcome = Outcome()
    var attempts: [String: Int] = [:]
    outcome.stop = await WalyAgentLoop.run(
        request: request, snapshot: { project },
        plan: { _, _, _, check in
            outcome.checks.append(check)
            return plans.isEmpty ? nil : plans[min(outcome.checks.count, plans.count) - 1]
        },
        perform: { step in
            if case .say(let text) = step {
                outcome.said.append(text)
                return .ok(WalyStepNote(text))
            }
            outcome.performed.append(step)
            if case .ask(let question, let answers) = step { return .asked(question: question, answers: answers) }
            attempts["\(step)", default: 0] += 1
            return fail(step, attempts["\(step)"]!) ? .failed("The design couldn’t be started.") : .ok("")
        },
        say: { outcome.said.append($0) }, stillWanted: { true }, history: history,
        ran: ran, circled: circled, identity: { identity[$0.lowercased()] ?? $0.lowercased() }
    )
    return outcome
}

private func answered(_ answer: String) -> [WalyStepRecord] {
    [WalyStepRecord(tool: "ask", ok: true, detail: "Should I change these?"),
     WalyStepRecord(tool: "ask", ok: true, detail: "Owner answered: \(answer)")]
}

private let nothingChanged = "I haven't changed anything."

/// Words in the request never override the plan.
@MainActor
struct WalyPlanIsTrustedTests {
    @Test(arguments: [
        "change the login button to just words, no icon", "don't design anything heavy, just make login plain",
        "no designs yet on login, only the heading",
    ])
    func wordsThatSoundDocOnlyStillEditTheScreen(request: String) async {
        let outcome = await run(request, [plan(edit("login"))])
        #expect(outcome.performed == [edit("login")])
        #expect(outcome.checks == [nil])
    }

    @Test(arguments: [
        ("Removing the icons from the Login screen.", WalyAgentStep.editScreen(id: "login", brief: "Remove the icons.")),
        ("Removing the pricing section from the plan doc.", WalyAgentStep.editDoc(id: "5b0c", brief: "Remove pricing.")),
    ])
    func removingPartOfSomethingIsAnEdit(line: String, step: WalyAgentStep) async {
        let outcome = await run("get rid of it", [plan(step, .say(line))])
        #expect(outcome.performed == [step])
        #expect(outcome.said == [line])
    }

    @Test(arguments: [
        "make the app dark", "fix the spacing on all screens", "make every screen dark so the photos pop",
        "make the onboarding dark", "make these dark",
    ])
    func aChangeToManyScreensIsNotSecondGuessed(request: String) async {
        let outcome = await run(request, [plan(edit("welcome"), edit("home"), edit("login"), type: "edit_full")])
        #expect(outcome.performed == [edit("welcome"), edit("home"), edit("login")])
        #expect(outcome.stop.kind == .finished)
    }
}

/// What Waly says is held against what ran.
@MainActor
struct WalyAgentHonestyTests {
    @Test(arguments: ["On it!", "Done.", "All set.", "Home is dark now.", "The screen has been updated."])
    func wordsForWorkThatNeverRanAreNotSaid(line: String) async {
        let outcome = await run("make home dark", [plan(say: line, type: "edit_full")])
        #expect(outcome.checks.count == 2)
        #expect(outcome.said == [nothingChanged])
        #expect(outcome.performed.isEmpty)
    }

    @Test func forgottenStepsRunOnTheSecondTry() async {
        let outcome = await run("make home dark, then add a notifications screen", [
            plan(say: "On it!", type: "edit_full"),
            plan(edit("home"), notifications, type: "edit_full"),
        ])
        #expect(outcome.performed == [edit("home"), notifications])
        #expect(!outcome.said.contains("On it!"))
    }

    @Test(arguments: ["hey how are you", "remind me what were charging and whats free? my cofounder is asking"])
    func aPlainAnswerTakesOneCall(request: String) async {
        let outcome = await run(request, [plan(say: "All good.", type: "answer")])
        #expect(outcome.said == ["All good."])
        #expect(outcome.checks == [nil])
        #expect(outcome.stop.history.map(\.tool) == ["say"])
    }

    @Test func wordsSaidBeforeTheWorkRunsAreNotSpoken() async {
        let outcome = await run("make home and login dark", [
            plan(edit("home"), edit("login"), say: "Home and Login are both dark now."),
        ])
        #expect(outcome.said.isEmpty)
    }

    @Test func afterAFailureTheResultSpeaksNotThePlanner() async {
        let outcome = await run("make home and login dark", [
            plan(edit("home"), edit("login"), type: "edit_full"),
            plan(say: "Home and Login are both dark now.", type: "answer"),
        ], fail: { step, _ in step == edit("login") })
        #expect(outcome.said.isEmpty)
        #expect(outcome.result == "Updated home: it dark. Couldn't update login, it dark: The design couldn’t be started")
    }

    @Test func aQuestionAskedBesideAChangeIsAnsweredAfterTheWork() async {
        let outcome = await run("make home dark and say when we launch", [
            plan(edit("home"), .readDoc(id: "5b0c"), type: "edit_full", done: false),
            plan(.say("We launch on 14 February."), type: "answer"),
        ])
        #expect(outcome.said == ["We launch on 14 February."])
        #expect(outcome.result?.contains("We launch on 14 February.") == true)
        #expect(outcome.result?.contains("Updated home") == true)
    }

    @Test func whatItCannotDoIsStillSaidBesideTheWork() async {
        let cannot = "I can't set reminders."
        let outcome = await run("make home dark and remind me tomorrow", [plan(edit("home"), .say(cannot))])
        #expect(outcome.said == [cannot])
        #expect(outcome.result?.contains(cannot) == true)
        #expect(outcome.result?.contains("Updated home") == true)
    }

    @Test func aFollowUpAnswerAfterWorkStaysWithTheResult() async {
        let outcome = await run("make home dark", [
            plan(edit("home"), type: "edit_full", done: false),
            plan(.say("Home is ready for the photos."), type: "answer"),
        ])
        #expect(outcome.result?.contains("Home is ready for the photos.") == true)
        #expect(outcome.result?.contains("Updated home") == true)
    }

    @Test func aFailedStepIsSkippedAndTheRestStillRun() async {
        let outcome = await run("make home dark and add notifications", [
            plan(edit("home"), notifications, type: "edit_full"),
        ], fail: { step, _ in step == edit("home") })
        #expect(outcome.performed == [edit("home"), edit("home"), notifications])
        #expect(outcome.result?.contains("Couldn't update home") == true)
        #expect(outcome.result?.contains("Added Notifications to Canvas") == true)
    }

    /// A real planner rewords the brief on every try, so a step is known by what it acts on.
    @Test func aStepRewordedAfterFailingIsTriedOnceMoreAndNoMore() async {
        let reworded = ["Make it dark.", "Use a dark theme.", "Dark background, light text.", "Go dark."].map {
            plan(.editScreen(id: "home", brief: $0), notifications, type: "edit_full")
        }
        let outcome = await run("make home dark and add notifications", reworded,
                                fail: { step, _ in step.tool == "edit_screen" })
        #expect(outcome.performed.map(\.tool) == ["edit_screen", "edit_screen", "create_screen"])
        #expect(outcome.result?.contains("Added Notifications to Canvas") == true)
        #expect(outcome.result?.localizedCaseInsensitiveContains("dark") == true)
    }

    @Test func aDifferentChangeOnTheSameScreenStillRunsAfterTwoFailures() async {
        let dark = WalyAgentStep.editScreen(id: "home", brief: "Make it dark.")
        let search = WalyAgentStep.editScreen(id: "home", brief: "Add a search bar.")
        let outcome = await run("make home dark and add a search bar", [
            plan(dark, search, type: "edit_full"),
        ], fail: { step, _ in step == dark })
        #expect(outcome.performed == [dark, dark, search])
        #expect(outcome.result?.contains("Couldn't update home") == true)
        #expect(outcome.result?.contains("search bar") == true)
    }

    @Test func aSecondChangePlannedOnlyAfterTwoFailuresStillRuns() async {
        let dark = WalyAgentStep.editScreen(id: "home", brief: "Make it dark.")
        let search = WalyAgentStep.editScreen(id: "home", brief: "Add a search bar.")
        let outcome = await run("make home dark and add a search bar", [
            plan(dark, search, type: "edit_full", done: false),
            plan(dark, search, type: "edit_full", done: false),
            plan(search, type: "edit_full"),
        ], fail: { step, _ in step == dark })
        #expect(outcome.performed == [dark, dark, search])
        #expect(outcome.result?.contains("search bar") == true)
    }

    @Test func aSecondDrawingStillRunsAfterTheFirstFailsTwice() async {
        let first = WalyAgentStep.draw(brief: "A trail map.")
        let second = WalyAgentStep.draw(brief: "A packing list.")
        let outcome = await run("draw a trail map and a packing list", [
            plan(first, second, type: "answer"),
        ], fail: { step, _ in step == first })
        #expect(outcome.performed == [first, first, second])
    }

    @Test func anUntitledScreenStillRunsAfterAnotherUntitledScreenFailsTwice() async {
        let first = WalyAgentStep.createScreen(brief: "A paywall.", title: nil)
        let second = WalyAgentStep.createScreen(brief: "A rewards page.", title: nil)
        let outcome = await run("add a paywall and a rewards page", [
            plan(first, second, type: "create_screen"),
        ], fail: { step, _ in step == first })
        #expect(outcome.performed == [first, first, second])
    }

    @Test func aSkippedRetryIsNamedWhenTheSameChangeAlreadyFailedTwice() async {
        let dark = WalyAgentStep.editScreen(id: "home", brief: "Make it dark.")
        let outcome = await run("make home dark", [
            plan(dark, type: "edit_full"),
            plan(dark, type: "edit_full"),
            plan(dark, type: "edit_full"),
        ], fail: { step, _ in step == dark })
        #expect(outcome.performed == [dark, dark])
        #expect(outcome.result?.contains("Couldn't update home") == true)
        #expect((outcome.result ?? "").components(separatedBy: "Couldn't update home").count == 2)
        #expect(outcome.result?.localizedCaseInsensitiveContains("dark") == true)
        #expect(outcome.result?.contains("I left home as it is") != true)
    }

    @Test func aSkippedChangeIsNamedWhenALaterChangeOnTheSameScreenSucceeds() async {
        let dark = WalyAgentStep.editScreen(id: "home", brief: "Make it dark.")
        let search = WalyAgentStep.editScreen(id: "home", brief: "Add a search bar.")
        let outcome = await run("make home dark and add a search bar", [
            plan(dark, search, type: "edit_full"),
        ], fail: { step, _ in step == dark })
        #expect(outcome.performed == [dark, dark, search])
        #expect(outcome.result?.localizedCaseInsensitiveContains("dark") == true)
        #expect(outcome.result?.contains("search bar") == true)
        #expect(outcome.result?.contains("I left home as it is") != true)
    }

    @Test func aFinishedScreenIsNotAddedAgainWhenTheWholePlanReturns() async {
        let paywall = WalyAgentStep.createScreen(brief: "A paywall.", title: "Paywall")
        let login = edit("login")
        var calls = 0
        let outcome = await run("add a paywall and make login dark", [
            plan(paywall, login, type: "create_screen"),
            plan(paywall, login, type: "create_screen"),
        ], fail: { step, attempt in
            calls += 1
            return step == login && attempt == 1
        })
        #expect(outcome.performed.filter { $0 == paywall }.count == 1)
        #expect(outcome.performed.contains(login))
        #expect(calls >= 2)
    }

    @Test func aRealSecondScreenWithANewBriefIsStillAdded() async {
        let first = WalyAgentStep.createScreen(brief: "A paywall.", title: "Paywall")
        let second = WalyAgentStep.createScreen(brief: "A yearly paywall.", title: "Paywall")
        let outcome = await run("add a paywall and another yearly one", [
            plan(first, type: "create_screen", done: false),
            plan(second, type: "create_screen"),
        ])
        #expect(outcome.performed == [first, second])
    }

    @Test func closingAPaneLetsTheOpenThatFailedBeTriedAgain() async {
        let outcome = await run("open the terminal", [
            plan(.open(.terminal), type: "answer"), plan(.open(.terminal), type: "answer"),
            plan(.close(.docs), .open(.terminal), type: "answer"), nothingLeft,
        ], fail: { step, attempt in step == .open(.terminal) && attempt < 3 })
        #expect(outcome.performed == [.open(.terminal), .open(.terminal), .close(.docs), .open(.terminal)])
    }
}

@MainActor
struct WalyAnsweredQuestionTests {
    @Test(arguments: ["No", "No, keep it", "no."])
    func noStopsEveryKindOfChange(answer: String) async {
        let outcome = await run("redo the login", [plan(edit("login"), notifications, .writeDoc(brief: "x", title: nil))],
                                history: answered(answer))
        #expect(outcome.performed.isEmpty)
        #expect(outcome.checks.isEmpty)
        #expect(outcome.said == ["Okay, I haven't changed anything."])
    }

    @Test func noAfterSomeWorkDoesNotClaimNothingChanged() async {
        let done = WalyResultSummary.record(step: edit("home"), ok: true, note: "")
        let outcome = await run("redo it all", [plan(edit("login"))], history: [done] + answered("No"), ran: [edit("home")])
        #expect(outcome.performed.isEmpty)
        #expect(outcome.said.isEmpty)
        #expect(outcome.result == "Updated home: it dark")
    }

    @Test(arguments: ["Yes", "Change all 5", "Login", "Not the header"])
    func anyOtherAnswerCarriesOn(answer: String) async {
        let outcome = await run("redo the login", [plan(edit("login"))], history: answered(answer))
        #expect(outcome.performed == [edit("login")])
    }

    @Test func whatRanBeforeTheQuestionIsStillKnownAfterIt() async {
        let first = await run("2 login options then ask", [plan(options("login"), .ask(question: "Which?", answers: ["A", "B"]))])
        #expect(first.stop.ran == [options("login")])
        let second = await run("2 login options then ask", [plan(edit("login"), edit("home")), nothingLeft],
                               history: first.stop.history + answered("A"), ran: first.stop.ran)
        #expect(second.performed == [edit("home")])
    }
}

@MainActor
struct WalyOriginalScreenTests {
    @Test func everyScreenWithOptionsIsLeftAlone() async {
        let outcome = await run("options for login and profile", [
            plan(options("login"), options("profile"), edit("login"), edit("Profile"), edit("home"), type: "variations"),
        ])
        #expect(outcome.performed == [options("login"), options("profile"), edit("home")])
        #expect(outcome.said == ["I left the original Login and Profile as they are."])
    }

    /// A circle on an open screen names only the element; the app knows which screen it is by id.
    @Test func aCircledElementOnTheOriginalIsLeftAlone() async {
        let outcome = await run("3 options of this with a green button", [plan(options("login"), green, type: "variations")],
                                circled: ["login"])
        #expect(outcome.performed == [options("login")])
        let other = await run("3 login options and make this green", [plan(options("login"), green, type: "variations")],
                              circled: ["home"])
        #expect(other.performed == [options("login"), green])
    }

    @Test func aScreenNamedByIdAndByKeyIsOneScreen() async {
        let outcome = await run("options and dark", [plan(options("login"), edit("9F3A"), type: "variations")],
                                identity: ["login": "9f3a", "9f3a": "9f3a"])
        #expect(outcome.performed == [options("login")])
    }

    @Test func nothingIsClaimedAboutAnOriginalThatAlreadyChanged() async {
        let outcome = await run("dark then options", [plan(options("login"), edit("login"), type: "variations"), nothingLeft],
                                ran: [edit("login")])
        #expect(outcome.performed == [options("login")])
        #expect(outcome.said.isEmpty)
    }
}

struct WalyResultHonestyTests {
    private func edited(_ name: String, ok: Bool = true) -> WalyStepRecord {
        WalyResultSummary.record(step: .editScreen(id: name, brief: "Restyle it to a dark theme with light text."),
                                 ok: ok, note: WalyStepNote(ok ? "" : "It couldn’t be started.", name: name))
    }

    @Test func manyScreensAreCountedRatherThanCutOff() {
        let history = ["Welcome", "Interests", "Home", "Login", "Trail Details", "Profile", "Settings"].map { edited($0) }
        #expect(WalyResultSummary.message(for: history)?.text == "Updated 7 screens")
        let failed = history + [edited("Paywall", ok: false)]
        #expect(WalyResultSummary.message(for: failed)?.text
                == "Updated 7 screens. Couldn't update Paywall, Restyle it to a dark theme with light text: It couldn’t be started")
    }

    @Test func aRetryThatWorkedLeavesNoFailureBehind() {
        let history = [edited("login", ok: false), edited("Login")]
        #expect(WalyResultSummary.message(for: history)?.text == "Updated Login: Restyle it to a dark theme with light text")
    }
}

struct WalyLongAnswerTests {
    /// An older app shows only the last say step, so the planner splits an answer only when the app says it may.
    @Test func theSnapshotSaysLongAnswersAreShownTogether() {
        let snapshot = WalyProjectSnapshot.render(WalySnapshotInput(projectName: "Trailmate"))
        #expect(snapshot.contains("Long answers:"))
    }
}
