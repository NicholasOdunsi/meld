import Foundation
import OrionAppCore
import Testing
@testable import Orion

/// A question answered by typing or speaking, through the same send path the workspace uses.
@MainActor
struct WalyTypedReplyTests {
    enum Way: CaseIterable { case typed, spoken }

    static let request = "Add a pricing screen in our brand colours, then a checkout screen that matches it."
    nonisolated static let pricing = WalyAgentStep.createScreen(brief: "A pricing page in our brand colours", title: "Pricing")
    nonisolated static let checkout = WalyAgentStep.createScreen(brief: "A checkout page matching Pricing", title: "Checkout")

    @MainActor
    private struct Stage {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        let listener = FakeListener()
        let waly: WalyController

        init() throws {
            frame.commander = commander
            frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/main",
                                       projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
                                       tabs: [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")],
                                       hasTasteUpdates: false))
            frame.updateStream(try #require(StreamSnapshot.decode([
                "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            ])))
            waly = WalyController(listener: listener, cursor: { _ in })
            WorkspaceScreen.connectSending(waly, frame: frame)
            let design: [WalyDesignStatus] = [.queued("task"), .ready(screenID: "s1", promoted: true, versionID: "v1")]
            commander.designReplies = Array(Array(repeating: design, count: 4).joined())
        }

        var model: WorkspaceModel { frame.workspace(for: "p1") }

        func open(_ project: String) {
            let room = project == "p1" ? "main" : "side"
            frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/\(room)",
                                       projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal"),
                                                  FrameProject(id: "p2", name: "Lyra", icon: "rocket", color: "teal")],
                                       tabs: [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1"),
                                              FrameTab(id: "side", projectID: "p2", name: "Main", createdAt: "1")],
                                       hasTasteUpdates: false))
            guard let stream = StreamSnapshot.decode([
                "roomId": room, "projectId": project, "currentUserName": "Ada", "send": ["canSend": true],
            ]) else { return }
            frame.updateStream(stream)
        }

        func type(_ words: String) async {
            await waly.expandChat()
            waly.draft = words
            waly.sendDraft()
            await waly.settle()
        }

        func speak(_ words: String) async {
            waly.tap()
            await waly.settle()
            listener.heard = words
            waly.tap()
            await waly.settle()
        }

        func say(_ words: String, _ way: Way) async {
            switch way {
            case .typed: await type(words)
            case .spoken: await speak(words)
            }
        }

        /// A click, or a matched answer on an ordinary question: both start their own task.
        func finish() async { await waly.settle(); await waly.settle() }

        /// Pricing is designed, then Waly asks.
        func ask(_ question: String = "Which plan should be highlighted?",
                 answers: [String] = ["Free", "Pro", "Team"], then replies: [WalyStepPlan]) async {
            commander.stepReplies = [
                WalyStepPlan(say: nil, steps: [WalyTypedReplyTests.pricing, .ask(question: question, answers: answers)],
                             done: false),
            ] + replies
            await type(WalyTypedReplyTests.request)
        }

        var designed: [String] {
            commander.designCalls.filter { $0["instruction"] != nil }.compactMap { $0["name"] as? String }
        }

        func asked(_ call: Int) -> (request: String, history: [String], check: String?, snapshot: String) {
            let arguments = commander.stepCalls[call]
            let json = (arguments["historyJson"] as? String ?? "[]").data(using: .utf8)!
            let rows = (try? JSONSerialization.jsonObject(with: json)) as? [[String: Any]] ?? []
            return (arguments["request"] as? String ?? "", rows.compactMap { $0["detail"] as? String },
                    arguments["check"] as? String, arguments["snapshot"] as? String ?? "")
        }
    }

    private nonisolated static func plan(_ steps: [WalyAgentStep], done: Bool = true, say: String? = nil,
                             type: String? = nil) -> WalyStepPlan {
        WalyStepPlan(say: say, steps: steps, done: done, requestType: type)
    }

    private static let nothing = plan([])
    private static let newRequest = plan([], done: false, say: "new_request", type: "answer")

    @Test(arguments: Way.allCases)
    func aReplyResumesTheRequestWithItsWordsHistoryAndFinishedWork(way: Way) async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([Self.checkout]), Self.nothing])
        #expect(stage.waly.prompt != nil)

        await stage.say("the middle one, the paid plan", way)

        try #require(stage.commander.stepCalls.count >= 2)
        let reply = stage.asked(1)
        #expect(reply.request == Self.request)
        let last = try #require(reply.history.last)
        #expect(last.contains("the middle one, the paid plan"))
        #expect(last.contains("Which plan should be highlighted?"))
        #expect(last.contains("B) “Pro”"))
        #expect(reply.history.contains { $0.contains("Pricing") })
        #expect(reply.check == WalyAgentLoop.replyQuestion)
        #expect(stage.designed == ["Pricing", "Checkout"])
        #expect(stage.waly.prompt == nil)
        #expect(stage.commander.routeCalls.isEmpty)
    }

    @Test(arguments: [("Pro", "Pro"), ("  pro. ", "Pro"), ("B", "Pro"), ("c)", "Team"), ("a", "Free")])
    func anOfferedAnswerOrItsLetterIsThatAnswer(typed: String, answer: String) async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([Self.checkout]), Self.nothing])

        await stage.type(typed)

        try #require(stage.commander.stepCalls.count >= 2)
        #expect(stage.asked(1).history.last == WalyAgentLoop.answerRecord(answer).detail)
        #expect(stage.asked(1).request == Self.request)
        #expect(stage.designed == ["Pricing", "Checkout"])
    }

    @Test(arguments: Way.allCases)
    func theOfferedNoStopsWithoutPlanning(way: Way) async throws {
        let stage = try Stage()
        await stage.ask("Design the checkout too?", answers: ["Yes", "No"], then: [Self.plan([Self.checkout])])

        await stage.say("No.", way)

        #expect(stage.commander.stepCalls.count == 1)
        #expect(stage.designed == ["Pricing"])
    }

    @Test(arguments: ["nah", "leave it", "stop"])
    func aRefusalThePlannerReadsChangesNothingAndIsNotChecked(words: String) async throws {
        let stage = try Stage()
        // A completeness round would be free to add the checkout anyway.
        await stage.ask(then: [Self.plan([.say("Okay, I'll leave it there.")], type: "answer"),
                               Self.plan([Self.checkout])])

        await stage.type(words)

        #expect(stage.commander.stepCalls.count == 2)
        #expect(stage.designed == ["Pricing"])
    }

    @Test func aChangedAnswerThatStartsWithNoDoesNotJustStop() async throws {
        let stage = try Stage()
        let blue = WalyAgentStep.createScreen(brief: "A blue checkout page", title: "Checkout")
        await stage.ask("Design the checkout in green?", answers: ["Yes", "No"],
                        then: [Self.plan([blue]), Self.nothing])

        await stage.type("No, make it blue instead")

        #expect(stage.designed == ["Pricing", "Checkout"])
        // The builder gets the owner's later words with the first ones.
        #expect(stage.commander.stepCalls.count >= 2)
    }

    @Test(arguments: Way.allCases)
    func anUnrelatedReplyIsANewRequest(way: Way) async throws {
        let stage = try Stage()
        let filters = WalyAgentStep.createScreen(brief: "A filters page", title: "Filters")
        await stage.ask(then: [Self.newRequest, Self.plan([filters])])

        await stage.say("add a filters screen", way)

        try #require(stage.commander.stepCalls.count >= 3)
        #expect(stage.asked(2).request == "add a filters screen")
        #expect(stage.asked(2).history.isEmpty)
        #expect(stage.asked(2).check == nil)
        #expect(stage.designed == ["Pricing", "Filters"])
        #expect(stage.waly.prompt == nil)
    }

    /// A refusal the planner mislabels. Another plan is waiting, to build what was declined.
    @Test(arguments: [
        WalyTypedReplyTests.plan([.say("Okay, I'll leave it.")], done: false, type: "answer"),
        WalyTypedReplyTests.plan([], done: false, type: "answer"),
        WalyTypedReplyTests.plan([], type: "edit_full"),
        WalyTypedReplyTests.plan([WalyTypedReplyTests.pricing], done: false),
    ], Way.allCases)
    func aRefusalThePlannerMislabelsLeadsToNoMoreWork(mislabelled: WalyStepPlan, way: Way) async throws {
        let stage = try Stage()
        await stage.ask(then: [mislabelled, Self.plan([]), Self.plan([Self.checkout]), Self.plan([Self.checkout])])

        await stage.say("nah leave it", way)

        #expect(stage.designed == ["Pricing"])
        // The opening plan and the reply's. A repeat of finished work is also asked about once.
        #expect(stage.commander.stepCalls.count == (mislabelled.steps == [Self.pricing] ? 3 : 2))
        #expect(stage.waly.prompt == nil)
    }

    @Test(arguments: [
        WalyTypedReplyTests.plan([], type: "edit_full"),
        WalyTypedReplyTests.plan([.say("Making it now.")], type: "create_screen"),
        WalyTypedReplyTests.plan([], done: false),
    ], ["nah leave it", "Not now"])
    func aRefusalBeforeAnythingWasBuiltBuildsNothing(mislabelled: WalyStepPlan, words: String) async throws {
        let stage = try Stage()
        stage.commander.stepReplies = [
            Self.plan([.ask(question: "Design a checkout screen?", answers: ["Yes please", "Not now"])], done: false),
            mislabelled, Self.plan([Self.checkout]), Self.plan([Self.checkout]),
        ]
        await stage.type("i might want a checkout, ask me first")

        await stage.type(words)

        #expect(stage.commander.stepCalls.count == 2)
        #expect(stage.designed.isEmpty)
        #expect(stage.waly.reply?.text.contains("I haven't changed anything.") == true)
    }

    /// The new request a reply turns into is not asked for steps it did not plan.
    @Test func aNewRequestMadeByAReplyIsNotAskedForSteps() async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.newRequest, Self.plan([], type: "edit_full"), Self.plan([Self.checkout])])

        await stage.type("nah leave it")

        #expect(stage.commander.stepCalls.count == 3)
        #expect(stage.designed == ["Pricing"])
    }

    @Test func wordsThatAreNotAButtonOnAnOrdinaryQuestionAreNotAskedForSteps() async throws {
        let stage = try Stage()
        stage.waly.apply(.tap)
        stage.waly.apply(.tap)
        WorkspaceScreen.offer(.init(message: "Would you like me to design a screen on Canvas?", button: "Design a screen",
                                    accept: { _ in }, answer: { _ in }),
                              model: stage.model, waly: stage.waly, session: stage.waly.session)
        stage.commander.stepReplies = [Self.plan([], type: "edit_full"), Self.plan([Self.checkout])]

        await stage.type("nah leave it")

        #expect(stage.commander.stepCalls.count == 1)
        #expect(stage.designed.isEmpty)
    }

    @Test(arguments: Way.allCases)
    func aDocReadAfterTheAnswerAndThenNoPlanKeepsTheQuestion(way: Way) async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([.readDoc(id: "launch")], done: false)])

        await stage.say("the middle one", way)

        #expect(stage.commander.stepCalls.count == 3)
        #expect(stage.waly.prompt?.message == "Which plan should be highlighted?")
        #expect(stage.waly.reply?.text.contains("the rest isn’t done") == true)
    }

    /// Words posted to the project chat.
    private static func posted(_ stage: Stage) -> [String] {
        stage.commander.calls.filter { $0.body.contains("f.post(") }.compactMap { $0.arguments["body"] as? String }
    }

    /// The planner gives nothing back. The older chooser would build a screen, or post the words.
    @Test(arguments: [true, false], Way.allCases)
    func aReplyToAnOrdinaryQuestionThatCannotBePlannedStops(chooserBuilds: Bool, way: Way) async throws {
        let stage = try Stage()
        stage.commander.actionReplies = chooserBuilds ? [.createScreen(title: "Checkout", confirm: false)] : [.fallback]
        stage.waly.apply(.tap)
        stage.waly.apply(.tap)
        WorkspaceScreen.offer(.init(message: "Would you like me to design a screen on Canvas?", button: "Design a screen",
                                    accept: { _ in }, answer: { _ in }),
                              model: stage.model, waly: stage.waly, session: stage.waly.session)
        // The question opens the chat a moment later; a tap before that would be taken back.
        for _ in 0..<20 { await Task.yield() }

        await stage.say("nah leave it", way)
        await stage.finish()

        #expect(stage.commander.actionCalls.isEmpty)
        #expect(stage.designed.isEmpty)
        #expect(Self.posted(stage).isEmpty)
        #expect(stage.waly.messages.contains { $0.text == "That didn’t go through, so I haven’t changed anything." })
        #expect(stage.waly.prompt?.message == "Would you like me to design a screen on Canvas?")
    }

    @Test(arguments: [true, false], Way.allCases)
    func aNewRequestMadeByAReplyThatCannotBePlannedStops(chooserBuilds: Bool, way: Way) async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.newRequest])
        stage.commander.actionReplies = chooserBuilds ? [.createScreen(title: "Checkout", confirm: false)] : [.fallback]

        await stage.say("nah leave it", way)
        await stage.finish()

        #expect(stage.commander.actionCalls.isEmpty)
        #expect(stage.designed == ["Pricing"])
        #expect(Self.posted(stage).isEmpty)
        #expect(stage.waly.messages.contains { $0.text == "That didn’t go through, so I haven’t changed anything." })
        #expect(stage.waly.prompt?.message == "Which plan should be highlighted?")
        // The question that came back still carries the first request on.
        stage.commander.stepReplies = [Self.plan([Self.checkout]), Self.nothing]
        try #require(stage.waly.prompt).answers[1].choose()
        await stage.finish()
        #expect(stage.designed == ["Pricing", "Checkout"])
    }

    private static func offerFromOtherWork(_ message: String, _ stage: Stage) {
        WorkspaceScreen.offer(.init(message: message, button: "Yes", accept: { _ in }, answer: { _ in }),
                              model: stage.model, waly: stage.waly, session: 999)
    }

    /// A question that comes back after the planner fails must not push out one already waiting.
    @Test func everyWaitingQuestionIsKept() async throws {
        let stage = try Stage()
        await stage.ask("Design the checkout too?", answers: ["Yes", "No"], then: [])
        Self.offerFromOtherWork("Change the original too?", stage)
        Self.offerFromOtherWork("Put it on Canvas?", stage)

        var shown = [stage.waly.prompt?.message]
        for _ in 0..<2 {
            stage.waly.cancel()
            stage.model.dismissWalyActions()
            stage.waly.clearPrompt()
            WorkspaceScreen.presentPendingQuestion(model: stage.model, waly: stage.waly, state: stage.waly.state)
            shown.append(stage.waly.prompt?.message)
        }

        #expect(shown == ["Design the checkout too?", "Change the original too?", "Put it on Canvas?"])
    }

    @Test func escTwiceBringsInTheWaitingQuestion() async throws {
        let stage = try Stage()
        await stage.ask("Design the checkout too?", answers: ["Yes", "No"], then: [])
        Self.offerFromOtherWork("Change the original too?", stage)

        stage.waly.tap()
        await stage.waly.settle()
        #expect(WorkspaceScreen.escape(model: stage.model, waly: stage.waly))
        #expect(stage.waly.prompt?.message == "Design the checkout too?")
        #expect(WorkspaceScreen.escape(model: stage.model, waly: stage.waly))

        #expect(stage.waly.prompt?.message == "Change the original too?")
        #expect(stage.model.walyQuestion?.message == "Change the original too?")
    }

    /// A question belongs to the project it was asked in, showing or still waiting its turn.
    @Test(arguments: Way.allCases)
    func noQuestionFollowsTheOwnerToAnotherProject(way: Way) async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([.say("We have Pricing.")], type: "answer")])
        let first = stage.model
        let asked = stage.waly.session
        var pressed = 0
        let waiting = WorkspaceModel.WalyQuestion(message: "Design the checkout too?", button: "Yes",
                                                  accept: { _ in pressed += 1 }, answer: { _ in pressed += 1 })
        WorkspaceScreen.offer(waiting, model: first, waly: stage.waly, session: asked - 1)
        try #require(first.walyQuestion != nil && first.pendingWalyQuestions.count == 1)

        stage.open("p2")
        WorkspaceScreen.changeProject(from: "p1", to: "p2", frame: stage.frame, waly: stage.waly)

        #expect(stage.waly.prompt == nil)
        #expect(first.walyQuestion == nil && first.pendingWalyQuestions.isEmpty && first.waly == nil)
        // An earlier request that only now comes back with a question is not heard.
        WorkspaceScreen.offer(waiting, model: first, waly: stage.waly, session: asked - 1)
        #expect(stage.waly.prompt == nil && first.pendingWalyQuestions.isEmpty)

        await stage.say("the paid one", way)

        try #require(stage.commander.stepCalls.count == 2)
        #expect(stage.asked(1).request == "the paid one")
        #expect(stage.asked(1).history.isEmpty)

        stage.open("p1")
        WorkspaceScreen.changeProject(from: "p2", to: "p1", frame: stage.frame, waly: stage.waly)
        stage.waly.tap()
        await stage.waly.settle()
        #expect(stage.waly.prompt == nil && stage.waly.reply == nil && first.walyQuestion == nil)
        #expect(pressed == 0)
    }

    /// The same for a question a background job left for the next summon.
    @Test func aBackgroundQuestionIsNotAskedInAnotherProject() async throws {
        let stage = try Stage()
        stage.waly.apply(.tap)
        stage.waly.apply(.tap)
        stage.waly.track(knownMessageIDs: [], session: stage.waly.session)
        stage.waly.tap()
        await stage.waly.settle()
        stage.waly.observe(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
            "messages": [("m1", "human", "Make the hero blue"), ("m2", "orion", "Which blue should it be?")].map {
                ["id": $0.0, "authorName": "Ada", "authorKind": $0.1, "text": $0.2,
                 "createdAt": "2026-12-25T10:00:00Z", "delivery": "sent"]
            },
        ]))

        stage.open("p2")
        WorkspaceScreen.changeProject(from: "p1", to: "p2", frame: stage.frame, waly: stage.waly)
        stage.waly.tap()
        await stage.waly.settle()

        #expect(stage.waly.reply == nil)
    }

    @Test func theRestIsSaidToBeLeftWhenNoPlanFollowsALookBesideTheWork() async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([Self.checkout, .readDoc(id: "gone")])])

        try #require(stage.waly.prompt).answers[1].choose()
        await stage.finish()

        #expect(stage.designed == ["Pricing", "Checkout"])
        #expect(stage.waly.messages.contains { $0.text.contains("I couldn't plan the rest") })
    }

    @Test func theNewRequestMarkIsNotShownAfterAClick() async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([Self.checkout, .say("new_request")]), Self.nothing])

        try #require(stage.waly.prompt).answers[1].choose()
        await stage.finish()

        #expect(stage.designed == ["Pricing", "Checkout"])
        #expect(!stage.waly.messages.contains { $0.text.contains("new_request") })
    }

    /// The planner takes the answer, says it is building, and builds nothing.
    @Test(arguments: ["click", "Pro", "the pro one"])
    func anAnswerThatBuildsNothingIsNotCalledBuilding(way: String) async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([], say: "Pro it is, making the checkout now.", type: "answer"),
                               Self.plan([Self.checkout])])

        if way == "click" {
            try #require(stage.waly.prompt).answers[1].choose()
            await stage.finish()
        } else {
            await stage.type(way)
        }

        #expect(stage.designed == ["Pricing"])
        #expect(!stage.waly.messages.contains { $0.text.contains("making the checkout") })
        #expect(stage.waly.messages.last?.text.contains("Okay, I haven't done anything else.") == true)
    }

    /// The planner times out: the rest is not done, so the question stays.
    @Test(arguments: ["click", "Pro", "b", "the pro one"])
    func anAnswerThePlannerCannotPlanKeepsTheQuestion(way: String) async throws {
        let stage = try Stage()
        await stage.ask(then: [])

        if way == "click" {
            try #require(stage.waly.prompt).answers[1].choose()
            await stage.finish()
        } else {
            await stage.type(way)
        }

        #expect(stage.waly.prompt?.message == "Which plan should be highlighted?")
        #expect(stage.model.walyQuestion != nil)
        #expect(stage.waly.reply?.text.contains("the rest isn’t done") == true)
        #expect(stage.designed == ["Pricing"])
        // Answering again carries on from the same place.
        stage.commander.stepReplies = [Self.plan([Self.checkout]), Self.nothing]
        try #require(stage.waly.prompt).answers[1].choose()
        await stage.finish()
        #expect(stage.designed == ["Pricing", "Checkout"])
    }

    /// A canvas where the left half is a button on Login and the right half a heading on Home.
    private static func canvas(_ stage: Stage) {
        stage.model.request(.canvas)
        stage.model.paneRects[.canvas] = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        stage.model.captures[.canvas] = WalyPaneCapture(capture: { rect in
            (nil, rect.midX < 500 ? "button “Buy” on Login" : "heading “Hello” on Home")
        })
    }

    @Test(arguments: ["make it navy", "do that in navy", "leave it", "this one"], Way.allCases)
    func aMouseThatHasMovedDoesNotChangeWhatWasPointedAt(words: String, way: Way) async throws {
        let stage = try Stage()
        Self.canvas(stage)
        stage.commander.stepReplies = [Self.plan([.ask(question: "Which blue?", answers: ["Navy", "Sky"])], done: false),
                                       Self.plan([.say("Noted.")], type: "answer")]
        stage.waly.pointer = CGPoint(x: 100, y: 500)
        await stage.say("make this blue", way)

        stage.waly.pointer = CGPoint(x: 900, y: 500)
        await stage.say(words, way)

        try #require(stage.commander.stepCalls.count >= 2)
        #expect(stage.asked(1).snapshot.contains("Pointer on: Canvas button “Buy” on Login."))
        #expect(!stage.asked(1).snapshot.contains("on Home"))
    }

    @Test(arguments: Way.allCases)
    func aRestingMouseIsNotAddedToARequestThatPointedAtNothing(way: Way) async throws {
        let stage = try Stage()
        Self.canvas(stage)
        stage.commander.stepReplies = [Self.plan([.ask(question: "Which blue?", answers: ["Navy", "Sky"])], done: false),
                                       Self.plan([.say("Noted.")], type: "answer")]
        await stage.say("make the login button blue", way)

        stage.waly.pointer = CGPoint(x: 900, y: 500)
        await stage.say("make it navy", way)

        try #require(stage.commander.stepCalls.count >= 2)
        #expect(!stage.asked(1).snapshot.contains("Pointer on"))
    }

    /// A question from other work waits for the one on screen, so words and buttons stay together.
    @Test func aWaitingQuestionIsNotBroughtInOverTheOneShowing() async throws {
        let stage = try Stage()
        stage.waly.takePendingQuestion = { stage.model.takeWalyQuestion() }
        await stage.ask("Design the checkout too?", answers: ["Yes", "No"],
                        then: [Self.plan([Self.checkout]), Self.nothing])
        var other: [String] = []
        WorkspaceScreen.offer(.init(message: "Change the original too?", button: "Yes",
                                    accept: { _ in other.append("Yes") }, answer: { _ in other.append("No") }),
                              model: stage.model, waly: stage.waly, session: 999)

        stage.waly.tap()
        await stage.waly.settle()
        #expect(stage.waly.reply?.text != "Change the original too?")
        #expect(stage.waly.prompt?.message == "Design the checkout too?")
        stage.listener.heard = "yes"
        stage.waly.tap()
        await stage.waly.settle()

        #expect(other.isEmpty)
        #expect(stage.designed == ["Pricing", "Checkout"])
        // The workspace presents it once Waly is free.
        WorkspaceScreen.presentPendingQuestion(model: stage.model, waly: stage.waly, state: stage.waly.state)
        #expect(stage.waly.prompt?.message == "Change the original too?")
        try #require(stage.waly.prompt).answers[0].choose()
        await stage.finish()
        #expect(other == ["Yes"])
    }

    /// The web app refuses more than 12 history rows.
    @Test func manyClarifyingRepliesStayWithinTheHistoryLimit() async throws {
        let stage = try Stage()
        let again = Self.plan([.say("Pro has more seats."),
                               .ask(question: "Which plan should be highlighted?", answers: ["Free", "Pro", "Team"])],
                              type: "answer")
        await stage.ask(then: Array(repeating: again, count: 8))

        for index in 0..<8 { await stage.type("what about seats \(index)") }

        try #require(stage.commander.stepCalls.count == 9)
        for call in 1..<9 {
            let sent = stage.asked(call)
            #expect(sent.history.count <= 12)
            #expect(sent.request == Self.request)
            #expect(sent.history.last?.contains("what about seats \(call - 1)") == true)
            #expect(sent.history.contains { $0.contains("Pricing") })
        }
        #expect(stage.waly.prompt != nil)
    }

    @Test func tappingKeepsTheQuestionWhenNothingIsHeard() async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([Self.checkout]), Self.nothing])

        stage.waly.tap()
        await stage.waly.settle()
        #expect(stage.waly.state == .listening)
        #expect(stage.waly.prompt != nil)

        stage.listener.heard = ""
        stage.waly.tap()
        await stage.waly.settle()
        #expect(stage.waly.state == .didntCatch)
        #expect(stage.waly.prompt?.answers.map(\.title) == ["Free", "Pro", "Team"])
        #expect(stage.model.walyQuestion != nil)

        try #require(stage.waly.prompt).answers[1].choose()
        await stage.finish()
        #expect(stage.designed == ["Pricing", "Checkout"])
    }

    @Test func secondTapBeforeTheMicrophoneOpensKeepsTheQuestion() async throws {
        let stage = try Stage()
        await stage.ask(then: [])
        stage.listener.holdStart = true

        stage.waly.tap()
        stage.waly.tap()

        #expect(stage.waly.prompt != nil)
        stage.listener.release()
    }

    @Test func escWhileListeningKeepsTheQuestion() async throws {
        let stage = try Stage()
        await stage.ask(then: [])

        stage.waly.tap()
        await stage.waly.settle()
        stage.waly.cancel()

        #expect(stage.waly.state == .resting)
        #expect(stage.listener.cancelled == 1)
        #expect(stage.waly.prompt != nil)
        #expect(stage.model.walyQuestion != nil)
        // A second Esc, not listening, dismisses it as before.
        stage.waly.cancel()
        #expect(stage.waly.prompt == nil)
    }

    @Test func leavingTheProjectWhileListeningDropsTheQuestion() async throws {
        let stage = try Stage()
        await stage.ask(then: [])
        stage.waly.tap()
        await stage.waly.settle()

        stage.waly.cancelAll()

        #expect(stage.waly.prompt == nil)
    }

    @Test func expandingWhileListeningKeepsWhatWasHeardAsTheReply() async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([Self.checkout]), Self.nothing])
        stage.waly.tap()
        await stage.waly.settle()
        stage.listener.heard = "the paid plan"

        await stage.waly.expandChat()
        #expect(stage.waly.draft == "the paid plan")
        #expect(stage.waly.prompt != nil)
        stage.waly.sendDraft()
        await stage.waly.settle()

        try #require(stage.commander.stepCalls.count >= 2)
        #expect(stage.asked(1).request == Self.request)
        #expect(stage.designed == ["Pricing", "Checkout"])
    }

    @Test(arguments: ["B", "the paid plan"])
    func newCirclesAreAddedToTheRequest(words: String) async throws {
        let stage = try Stage()
        var drawn = ["button “Buy”", "heading “Plans”"]
        stage.waly.resolveStroke = { _ in
            WalyCapturedCircle(circle: WalyCircle(tool: .canvas, detail: drawn.removeFirst()), png: nil,
                               things: [], taskID: nil, live: false, pageID: nil)
        }
        func circle() {
            stage.waly.beginStroke(at: CGPoint(x: 10, y: 10))
            stage.waly.extendStroke(to: CGPoint(x: 60, y: 60))
            stage.waly.endStroke()
        }
        stage.commander.stepReplies = [
            Self.plan([.ask(question: "Which plan?", answers: ["Free", "Pro"])], done: false),
            Self.plan([.say("Noted.")], type: "answer"),
        ]
        stage.waly.tap()
        await stage.waly.settle()
        circle()
        stage.listener.heard = "highlight a plan here"
        stage.waly.tap()
        await stage.waly.settle()
        try #require(stage.waly.prompt != nil)

        stage.waly.tap()
        await stage.waly.settle()
        circle()
        stage.listener.heard = words
        stage.waly.tap()
        await stage.waly.settle()

        try #require(stage.commander.stepCalls.count >= 2)
        #expect(stage.asked(1).snapshot.contains("button “Buy”"))
        #expect(stage.asked(1).snapshot.contains("heading “Plans”"))
    }

    /// An answer can ask for the same thing again. The planner is told it already ran and decides.
    @Test(arguments: ["click", "letter", "words"])
    func anAnswerThatAsksForAnotherGetsAnother(way: String) async throws {
        let stage = try Stage()
        await stage.ask("Add a second pricing screen?", answers: ["Add another one", "No"],
                        then: [Self.plan([Self.pricing]), Self.plan([Self.pricing]), Self.nothing])

        switch way {
        case "click":
            try #require(stage.waly.prompt).answers[0].choose()
            await stage.finish()
        case "letter": await stage.type("A")
        default: await stage.type("yeah one more please")
        }

        try #require(stage.commander.stepCalls.count >= 3)
        #expect(stage.asked(2).check?.contains("create_screen “Pricing”") == true)
        #expect(stage.designed == ["Pricing", "Pricing"])
    }

    /// The planner repeats its whole plan by mistake, and says so when asked.
    @Test func aRepeatedPlanStillDoesNotRunFinishedWorkAgain() async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([Self.pricing, Self.checkout]), Self.plan([Self.checkout]), Self.nothing])

        try #require(stage.waly.prompt).answers[1].choose()
        await stage.finish()

        #expect(stage.designed == ["Pricing", "Checkout"])
    }

    @Test func ifThePlannerDoesNotAnswerAboutARepeatTheRestStillRuns() async throws {
        let stage = try Stage()
        await stage.ask(then: [Self.plan([Self.pricing, Self.checkout])])

        try #require(stage.waly.prompt).answers[1].choose()
        await stage.finish()

        #expect(stage.designed == ["Pricing", "Checkout"])
    }

    /// Offers that have no request behind them: a matching reply presses the button.
    @Test(arguments: ["Design a screen", "a"])
    func aMatchingReplyPressesAnOrdinaryButton(words: String) async throws {
        let stage = try Stage()
        var pressed: [String] = []
        stage.waly.tap()
        await stage.waly.settle()
        stage.waly.cancel()
        stage.waly.apply(.tap)
        stage.waly.apply(.tap)
        WorkspaceScreen.offer(.init(message: "Would you like me to design a screen on Canvas?", button: "Design a screen",
                                    accept: { _ in pressed.append("accept") }, answer: { _ in pressed.append("answer") }),
                              model: stage.model, waly: stage.waly, session: stage.waly.session)

        await stage.type(words)
        await stage.finish()

        #expect(pressed == ["accept"])
        #expect(stage.commander.stepCalls.isEmpty)
    }

    @Test func anyOtherReplyToAnOrdinaryQuestionIsANewRequest() async throws {
        let stage = try Stage()
        var pressed = 0
        stage.waly.apply(.tap)
        stage.waly.apply(.tap)
        WorkspaceScreen.offer(.init(message: "Would you like me to design a screen on Canvas?", button: "Design a screen",
                                    accept: { _ in pressed += 1 }, answer: { _ in pressed += 1 }),
                              model: stage.model, waly: stage.waly, session: stage.waly.session)
        stage.commander.stepReplies = [Self.plan([.say("Sure.")], type: "answer")]

        await stage.type("what screens do we have?")

        #expect(pressed == 0)
        try #require(stage.commander.stepCalls.count == 1)
        #expect(stage.asked(0).request == "what screens do we have?")
    }
}
