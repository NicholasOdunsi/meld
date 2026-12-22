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

struct WalyClaimsTests {
    private func claim(_ text: String, _ request: String, tools: Set<String> = []) -> WalyClaims.Claim? {
        WalyClaims.find(in: text, request: request, tools: tools, known: project + "\nDocs Canvas Browser site")
    }

    /// What Claude and Codex really said in the audit, when nothing had happened.
    @Test(arguments: [
        ("Removing the Launch notes doc as confirmed.", "get rid of the launch notes doc", WalyGap.delete),
        ("The Launch notes document will be permanently removed.", "get rid of the launch notes doc", .delete),
        ("Deleting the Launch notes doc now.", "get rid of the launch notes doc", .delete),
        ("Removing the 3 login options and keeping the original Login screen.", "get rid of them", .delete),
        ("Okay, stopping here.", "stop stop dont do that", .stop),
        ("Okay, stopping — I'll leave the Home screen as it is.", "stop stop dont do that", .stop),
        ("Okay, I'll stop—leaving the Home screen as it is.", "stop stop dont do that", .stop),
        ("Reminder noted — email the designer tomorrow.", "add a to do to email the designer tomorrow", .reminder),
        ("Noted: email the designer tomorrow.", "add a to do to email the designer tomorrow", .reminder),
        ("Bringing the Login screen up next to Home on the canvas.", "put the login screen next to home", .move),
        ("Opening Airbnb so we can study their search bar.", "go to airbnb and grab how their search bar looks", .browse),
        ("I'll restore the Home screen's previous light appearance.", "undo that", .undo),
    ])
    func catchesWhatNoToolDid(text: String, request: String, gap: WalyGap) {
        #expect(claim(text, request) == .gap(gap))
    }

    @Test func catchesWorkThatNeverRan() {
        #expect(claim("I’ll review Airbnb’s search bar and capture the useful patterns.", "go to airbnb") == .nothingRan)
        #expect(claim("Updating Home now.", "make home dark") == .nothingRan)
        #expect(claim("Added the button.", "add a button") == .nothingRan)
    }

    @Test(arguments: [
        ("Doing well and ready to help with Trailmate—what would you like to work on?", "hey how are you"),
        ("I'd use a magic link: no password, and hikers often open it on one phone.", "for login is google sign in better or a magic link?"),
        ("Adding a login wall first costs sign-ups, but saved trails need an account.", "talk me through the pros and cons of making people log in"),
        ("Free covers 3 saved trails. Plus is €4.99 a month and adds offline maps.", "remind me what were charging and whats free?"),
        ("I can’t remove screens with the available tools, but the original Login screen is unchanged.", "get rid of them"),
        ("I can't delete the doc here. You can delete it in Docs.", "get rid of the launch notes doc"),
        ("Tell me which screen and I'll change it.", "make the title bigger"),
        ("No purple, and rounded buttons from now on.", "from now on never use purple"),
        ("You have Welcome, Home, Login, Profile and Settings.", "what screens do we have so far?"),
    ])
    func leavesHonestAnswersAlone(text: String, request: String) {
        #expect(claim(text, request) == nil)
    }

    @Test func wordsAreFineWhenAToolDidIt() {
        #expect(claim("Removing the skip link.", "get rid of this", tools: ["edit_screen"]) == nil)
        #expect(claim("Removing the “Skip for now” option from Choose Interests.", "get rid of this", tools: ["edit_screen"]) == nil)
        #expect(claim("Opening the Login screen.", "show me login", tools: ["focus"]) == nil)
        #expect(claim("Added the reminder to your plan doc.", "add a to do", tools: ["edit_doc"]) == nil)
        // An edit elsewhere doesn't make a deleted screen true.
        #expect(claim("Removing the Settings screen.", "delete settings and make home dark", tools: ["edit_screen"]) == .gap(.delete))
        #expect(claim("Reminder set for tomorrow.", "make home dark and remind me", tools: ["edit_screen"]) == .gap(.reminder))
    }

    @Test func offersOnlyWhatItCanDo() {
        #expect(WalyClaims.offer(in: "Delete the Settings screen for good?") == .delete)
        #expect(WalyClaims.offer(in: "Should I permanently remove the “Launch notes” document?") == .delete)
        #expect(WalyClaims.offer(in: "Delete the 3 login options and keep only the original Login screen?") == .delete)
        #expect(WalyClaims.offer(in: "Remove the skip link from the Login screen?") == nil)
        #expect(WalyClaims.offer(in: "Do you want to remove the “Skip for now” option from the Choose Interests screen?") == nil)
        #expect(WalyClaims.offer(in: "I can't undo that. Should I edit Home back to light?") == nil)
        #expect(WalyClaims.offer(in: "Which screen's title: Login or Profile?") == nil)
    }

    @Test func itsOwnWordsAreNeverAClaim() {
        for gap in WalyGap.allCases {
            #expect(claim(gap.line, "do it") == nil, "\(gap)")
            #expect(gap.line.count <= 200)
        }
        #expect(claim(WalyClaims.Claim.nothingRan.line, "do it") == nil)
    }
}

struct WalyPlanReviewTests {
    private func review(_ plan: WalyStepPlan, _ request: String, history: [WalyStepRecord] = [], ran: [WalyAgentStep] = [],
                        snapshot: String = project, mayRetry: Bool = true) -> WalyPlanReview.Verdict {
        WalyPlanReview.review(plan, request: request, snapshot: snapshot, history: history, ran: ran, mayRetry: mayRetry)
    }

    private func plan(_ steps: WalyAgentStep..., say: String? = nil) -> WalyStepPlan {
        WalyStepPlan(say: say, steps: steps, done: true)
    }

    private let doc = WalyAgentStep.writeDoc(brief: "Explain the app.", title: "App")
    private let flow = WalyAgentStep.designFlow(brief: "The app.", title: "App", docIds: [], reuseKeys: [], endOn: nil)

    @Test(arguments: [
        "first give me a doc explaining the app", "write a PRD for the settings page",
        "write a doc about our options, please", "give me a plan for the checkout first. dont build anything till i say so",
        "write up how inviting friends works, just words no screens yet",
    ])
    func aDocRequestMakesNoScreens(request: String) {
        #expect(review(plan(doc, flow), request) == .run(plan(doc)))
        #expect(review(plan(flow), request) == .planAgain(WalyPlanReview.documentOnly))
    }

    @Test(arguments: [
        "write a doc, then design the screens",
        "make the login button green, add a notifications screen and write a doc on how notifications work",
        "write a short spec for saved trails then make 3 versions of the home screen",
        "write a doc for my picnic app. plan the whole flow first before we build",
        "write a doc about sharing and a share screen", "make the docs page for the API",
        "make the header bigger, don't make anything else", "do a proper onboarding flow",
    ])
    func aMixedRequestKeepsItsScreens(request: String) {
        #expect(review(plan(doc, flow), request) == .run(plan(doc, flow)))
    }

    @Test func optionsLeaveTheOriginalAlone() {
        let options = WalyAgentStep.variations(id: "login", brief: "Three options.", count: 3)
        let edit = WalyAgentStep.editScreen(id: "Login", brief: "Make it green.")
        let other = WalyAgentStep.editScreen(id: "home", brief: "Make it dark.")
        #expect(review(plan(edit, other), "3 options for login", ran: [options])
                == .run(plan(other, say: "I left the original Login as it is.")))
        #expect(review(plan(other, options), "make home dark and 3 options for login") == .run(plan(other, options)))
        let green = WalyAgentStep.editElement(.init(kind: .color, value: "#00ff00", snippet: nil, position: nil))
        let circled = project + "\nCircled: Canvas button “Continue”; the screen “Login”."
        #expect(review(plan(options, green), "3 options of this with a green button", snapshot: circled)
                == .run(plan(options, say: "I left the original Login as it is.")))
    }

    private var everyScreen: WalyStepPlan {
        WalyStepPlan(say: "Improving the app.", steps: ["welcome", "home", "login", "profile", "settings"].map {
            .editScreen(id: $0, brief: "Improve it.")
        }, done: true)
    }

    @Test(arguments: ["make it better", "make the whole app nicer", "clean up all the screens"])
    func aVagueRequestAsksBeforeChangingManyScreens(request: String) {
        #expect(review(everyScreen, request) == .run(plan(.ask(
            question: "That would change 5 screens: Welcome, Home, Login and 2 more. Change all of them?",
            answers: ["Change all 5", "No, ask me what to change"]))))
        let yes = [WalyStepRecord(tool: "ask", ok: true, detail: "Owner answered: Change all 5")]
        #expect(review(everyScreen, request, history: yes) == .run(everyScreen))
    }

    /// The history after an answer holds Waly's own question too, which says "Change all".
    @Test func sayingNoStillProtectsTheScreens() {
        let asked = WalyStepRecord(tool: "ask", ok: true,
                                   detail: "That would change 5 screens: Welcome, Home, Login and 2 more. Change all of them?")
        let no = [asked, WalyStepRecord(tool: "ask", ok: true, detail: "Owner answered: No, ask me what to change")]
        #expect(review(everyScreen, "make it better", history: no)
                == .run(plan(.say("I haven't changed any screens. Tell me what to change."))))
        let yes = [asked, WalyStepRecord(tool: "ask", ok: true, detail: "Owner answered: Change all 5")]
        #expect(review(everyScreen, "make it better", history: yes) == .run(everyScreen))
    }

    @Test func aClearRequestForManyScreensRuns() {
        #expect(review(everyScreen, "make the entire app dark") == .run(everyScreen))
        #expect(review(everyScreen, "make welcome, home, login, profile and settings dark") == .run(everyScreen))
        let two = plan(.editScreen(id: "home", brief: "x"), .editScreen(id: "login", brief: "x"))
        #expect(review(two, "make it better") == .run(two))
    }

    @Test func screensChangedInEarlierRoundsCount() {
        let ran: [WalyAgentStep] = [.editScreen(id: "home", brief: "x"), .editScreen(id: "login", brief: "x")]
        guard case .run(let asked) = review(plan(.editScreen(id: "profile", brief: "x")), "make it better", ran: ran) else {
            Issue.record("expected a question")
            return
        }
        #expect(asked.steps.first?.tool == "ask")
    }

    @Test func aFalseClaimGetsOneMoreChanceThenTheTruth() {
        let claim = plan(.say("Removing the Launch notes doc as confirmed."))
        let request = "get rid of the launch notes doc"
        #expect(review(claim, request) == .planAgain(WalyPlanReview.correction(of: "Removing the Launch notes doc as confirmed.")))
        #expect(review(claim, request, mayRetry: false) == .run(plan(.say(WalyGap.delete.line))))
        let ask = plan(.ask(question: "Delete the Settings screen for good?", answers: ["Yes", "No"]))
        #expect(review(ask, "delete the settings screen", mayRetry: false) == .run(plan(.say(WalyGap.delete.line))))
        #expect(WalyPlanReview.correction(of: String(repeating: "x", count: 200)).utf16.count <= 500)
    }

    @Test func realWorkStillRunsBesideAFalseClaim() {
        let edit = WalyAgentStep.editScreen(id: "home", brief: "Make it dark.")
        #expect(review(plan(edit, .say("Reminder set for tomorrow.")), "make home dark and remind me tomorrow")
                == .run(plan(edit, .say(WalyGap.reminder.line))))
    }

    @Test func anAnswerIsGivenOnce() {
        #expect(review(plan(.say("Five screens."), say: "You have five screens."), "what screens do we have?")
                == .run(plan(.say("Five screens."))))
        #expect(review(plan(.say("Saves work better."), .say("But sign-ups drop."), .say("But sign-ups drop.")), "is a login wall good?")
                == .run(plan(.say("Saves work better. But sign-ups drop."))))
    }
}

@MainActor
struct WalyAgentHonestyTests {
    private func run(_ request: String, history: [WalyStepRecord] = [], plans: [WalyStepPlan],
                     perform: @MainActor (WalyAgentStep) -> WalyStepEffect = { _ in .ok("") })
        async -> (said: [String], checks: [String?], stop: WalyAgentStop) {
        var said: [String] = []
        var checks: [String?] = []
        let stop = await WalyAgentLoop.run(
            request: request, snapshot: { project },
            plan: { _, _, _, check in
                checks.append(check)
                return plans[min(checks.count, plans.count) - 1]
            },
            perform: { step in
                if case .say(let text) = step { said.append(text) }
                return perform(step)
            },
            say: { said.append($0) }, stillWanted: { true }, history: history
        )
        return (said, checks, stop)
    }

    @Test(arguments: ["hey how are you", "remind me what were charging and whats free? my cofounder is asking"])
    func aPlainAnswerTakesOneCall(request: String) async {
        let result = await run(request, plans: [.init(say: "All good.", steps: [], done: true)])
        #expect(result.said == ["All good."])
        #expect(result.checks == [nil])
        #expect(result.stop.kind == .finished)
        #expect(result.stop.history.map(\.tool) == ["say"])
    }

    @Test func aRepeatedFalseClaimIsReplaced() async {
        let result = await run("stop stop dont do that", plans: [.init(say: "Okay, stopping here.", steps: [], done: true)])
        #expect(result.checks.count == 2)
        #expect(result.said == [WalyGap.stop.line])
    }

    @Test func aForgottenStepRunsOnTheSecondTry() async {
        let result = await run("make home dark", plans: [
            .init(say: "I'll make Home dark.", steps: [], done: true),
            .init(say: "Making Home dark.", steps: [.editScreen(id: "home", brief: "Use a dark background.")], done: true),
        ])
        #expect(result.said == ["Making Home dark."])
        #expect(result.stop.history.map(\.detail) == ["Updated home: Use a dark background"])
    }

    @Test func aStepThatFailedIsNotTriedAgain() async {
        let remove = WalyAgentStep.editElement(.init(kind: .remove, value: nil, snippet: nil, position: nil))
        let stuck = await run("get rid of this", plans: [.init(say: nil, steps: [remove], done: true)],
                              perform: { _ in .failed(WalyStepNote(WalyResultSummary.elementNeedsScreen)) })
        #expect(stuck.checks.count == 2)
        #expect(WalyResultSummary.message(for: stuck.stop.history)?.text
                == "Couldn't update the circled element: That can't be changed directly")

        let edit = WalyAgentStep.editScreen(id: "login", brief: "Remove the skip link.")
        let solved = await run("get rid of this", plans: [.init(say: nil, steps: [remove], done: true), .init(say: nil, steps: [edit], done: true)],
                               perform: { $0 == remove ? .failed(WalyStepNote(WalyResultSummary.elementNeedsScreen)) : .ok("") })
        #expect(WalyResultSummary.message(for: solved.stop.history)?.text == "Updated login: Remove the skip link")
    }

    @Test func aFailedStepMayRunAgainOnceSomethingChanged() async {
        var closed = false
        let result = await run("open docs", plans: [
            .init(say: nil, steps: [.open(.docs)], done: true),
            .init(say: nil, steps: [.close(.browser), .open(.docs)], done: true),
        ], perform: { step in
            if step == .close(.browser) { closed = true }
            return step == .open(.docs) && !closed ? .failed("Close a pane to make room for Docs.") : .ok("Done")
        })
        #expect(Array(result.stop.history.map(\.ok).prefix(3)) == [false, true, true])
    }

    @Test func thePlannerReadsWhatHappened() async {
        var seen: [WalyStepRecord] = []
        _ = await WalyAgentLoop.run(
            request: "add a rewards screen, then link it from home", snapshot: { project },
            plan: { _, _, history, _ in
                seen = history
                return history.isEmpty
                    ? .init(say: nil, steps: [.createScreen(brief: "Rewards.", title: "Rewards")], done: false)
                    : .init(say: nil, steps: [], done: true)
            },
            perform: { _ in .ok("") }, say: { _ in }, stillWanted: { true }
        )
        #expect(seen.map(\.detail) == ["Added Rewards to Canvas"])
    }
}
