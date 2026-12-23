import Foundation
import Testing
@testable import OrionAppCore

struct WalyProjectSnapshotTests {
    @Test func openDocComesFirstAndNewerDocsBeforeOlderOnes() {
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_800_000_000)
        let text = WalyProjectSnapshot.render(WalySnapshotInput(
            projectName: "Pocket Picnic",
            docs: [
                WalySnapshotDoc(id: "old", title: "Older", updatedAt: older, text: "old text"),
                WalySnapshotDoc(id: "open", title: "Plan", text: "open text", isOpen: true),
                WalySnapshotDoc(id: "new", title: "Newer", updatedAt: newer, text: "new text"),
            ]
        ))
        let open = text.range(of: "Doc open")
        let recent = text.range(of: "Doc new")
        let aged = text.range(of: "Doc old")
        #expect(open != nil && recent != nil && aged != nil)
        if let open, let recent, let aged {
            #expect(open.lowerBound < recent.lowerBound)
            #expect(recent.lowerBound < aged.lowerBound)
        }
        #expect(text.contains("Doc open: Plan (open)"))
        #expect(text.contains("open text"))
        #expect(text.contains("The product is the project, never Orion."))
    }

    @Test func keepsEightDocsAndCapsTheOpenDocAndThePreviews() {
        var docs = [WalySnapshotDoc(id: "open", title: "Plan", text: "START" + String(repeating: "a", count: 13_000) + "TAIL", isOpen: true)]
        for index in 0..<8 {
            let when = Date(timeIntervalSince1970: TimeInterval(index))
            docs.append(WalySnapshotDoc(id: "d\(index)", title: "Doc \(index)", updatedAt: when,
                                        text: String(repeating: "x", count: 700) + "END\(index)"))
        }
        let text = WalyProjectSnapshot.render(WalySnapshotInput(projectName: "Pocket Picnic", docs: docs))
        #expect(text.contains("START"))
        #expect(!text.contains("TAIL"))
        #expect(text.contains("Doc d7"))
        #expect(!text.contains("Doc d0"))
        #expect(!text.contains("END7"))
        #expect(text.utf16.count <= WalyProjectSnapshot.maxCharacters)
    }

    @Test func dropsRecentNotesAndOldDocsBeforeTheProjectAndTheOpenDoc() {
        var docs = [WalySnapshotDoc(id: "open", title: "Plan", text: String(repeating: "p", count: 12_000), isOpen: true)]
        for index in 0..<8 {
            docs.append(WalySnapshotDoc(
                id: "d\(index)", title: "Extra \(index)",
                updatedAt: Date(timeIntervalSince1970: TimeInterval(index)),
                text: String(repeating: "q", count: 600)
            ))
        }
        var screens: [WalySnapshotScreen] = []
        for index in 0..<30 {
            screens.append(WalySnapshotScreen(key: "s\(index)", name: "Screen \(index)", formFactor: "mobile"))
        }
        let text = WalyProjectSnapshot.render(WalySnapshotInput(
            projectName: "Pocket Picnic",
            docs: docs,
            screens: screens,
            recent: [WalyRecentRequest(request: "RECENT-UNIQUE", did: "make_board")]
        ))
        #expect(text.utf16.count <= WalyProjectSnapshot.maxCharacters)
        #expect(text.contains("Project: Pocket Picnic"))
        #expect(text.contains("Doc open"))
        #expect(!text.contains("RECENT-UNIQUE"))
        #expect(!text.contains("Extra 0"))
    }

    @Test func listsBoardsApartFromScreens() {
        let text = WalyProjectSnapshot.render(WalySnapshotInput(
            projectName: "Pocket Picnic",
            panes: [WalySnapshotPane(tool: .canvas)],
            focused: .canvas,
            screens: [
                WalySnapshotScreen(key: "home", name: "Home", formFactor: "mobile", flow: "Onboarding"),
                WalySnapshotScreen(key: "board-fonts", name: "Fonts", formFactor: "desktop"),
                WalySnapshotScreen(key: "colours", name: "Colours", formFactor: "desktop", markedBoard: true),
            ],
            linkedSite: "pocket/picnic",
            previewRunning: true
        ))
        #expect(text.contains("Screen home: Home (mobile) in Onboarding"))
        #expect(text.contains("Board board-fonts: Fonts"))
        #expect(text.contains("Board colours: Colours"))
        #expect(!text.contains("Screen board-fonts"))
        #expect(!text.contains("Screen colours"))
        #expect(text.contains("Open panes: Canvas (focused)."))
        #expect(text.contains("Linked site: pocket/picnic"))
        #expect(text.contains("Preview running: yes"))
    }

    @Test func aSmallSnapshotKeepsTheRecentNote() {
        let text = WalyProjectSnapshot.render(WalySnapshotInput(
            projectName: "Pocket Picnic",
            recent: [WalyRecentRequest(request: "make it blue", did: "edit_element")]
        ))
        #expect(text.contains("Recent: \"make it blue\" → edit_element"))
    }

    @Test func listsRunningJobsAheadOfOlderNotes() {
        let text = WalyProjectSnapshot.render(WalySnapshotInput(
            projectName: "Pocket Picnic",
            recent: [WalyRecentRequest(request: "make it blue", did: "edit_element")],
            jobs: [
                WalySnapshotJob(title: "Plan A Picnic", tool: "design_flow"),
                WalySnapshotJob(title: "Fonts", tool: "make_board"),
            ]
        ))
        #expect(text.contains("Running: Plan A Picnic (design_flow), Fonts (make_board)."))
        let running = text.range(of: "Running:")
        let recent = text.range(of: "Recent:")
        #expect(running != nil && recent != nil)
        if let running, let recent { #expect(running.lowerBound < recent.lowerBound) }
    }
}

struct WalyStepPlanTests {
    @Test func parsesTheRecordedPlans() throws {
        let plans = [
            (#"{"say":"I'll put your colours and fonts on the canvas.","steps":[{"tool":"make_board","brief":"Show the project's colours and fonts as one visual board.","title":"Colours and fonts"}],"done":true}"#, ["make_board"]),
            (#"{"say":"I'll plan onboarding.","steps":[{"tool":"design_flow","brief":"A proper onboarding flow.","title":"Onboarding","docIds":["doc-picnic"],"reuseKeys":["choose-your-vibe"],"endOn":"home"}],"done":true}"#, ["design_flow"]),
            (#"{"say":"I'll write the plan, then design the flow.","steps":[{"tool":"write_doc","brief":"A plan.","title":"Picnic plan"},{"tool":"design_flow","brief":"The flow.","title":"Picnic","docIds":[],"reuseKeys":[],"endOn":null}],"done":true}"#, ["write_doc", "design_flow"]),
            (#"{"say":"I'll write a short doc about the colours, then put the design system on the canvas.","steps":[{"tool":"write_doc","brief":"A short doc about the colours.","title":"Colours"},{"tool":"make_board","brief":"Show the design system as one visual board.","title":"Design system"}],"done":true}"#, ["write_doc", "make_board"]),
            (#"{"say":"I'll open the site.","steps":[{"tool":"show_site"}],"done":true}"#, ["show_site"]),
            (##"{"say":"I'll make that red.","steps":[{"tool":"edit_element","edit":{"kind":"color","value":"#ef4444","snippet":null,"position":null}}],"done":true}"##, ["edit_element"]),
            (#"{"say":"I'll make a settings screen.","requestType":"create_screen","steps":[{"tool":"create_screen","brief":"A settings screen.","title":"Settings"}],"done":true}"#, ["create_screen"]),
            (#"{"say":"I'll make five options.","requestType":"variations","steps":[{"tool":"variations","id":"home","brief":"Five options.","count":5}],"done":true}"#, ["variations"]),
        ]
        for (json, tools) in plans {
            let plan = try #require(WalyStepPlan.parse(json: json))
            #expect(plan.steps.map(\.tool) == tools)
            #expect(plan.done)
        }
    }

    @Test func rejectsAPlanTheContractWouldReject() {
        #expect(WalyStepPlan.parse(json: #"{"say":null,"steps":[{"tool":"open","pane":"terminal"}],"done":true}"#) == nil)
        #expect(WalyStepPlan.parse(json: #"{"say":null,"steps":[{"tool":"draw","brief":"x"}],"done":true,"extra":1}"#) == nil)
        #expect(WalyStepPlan.parse(json: #"{"say":null,"done":true}"#) == nil)
        let tooMany = (0..<13).map { _ in #"{"tool":"show_site"}"# }.joined(separator: ",")
        #expect(WalyStepPlan.parse(json: #"{"say":null,"steps":[\#(tooMany)],"done":true}"#) == nil)
    }
}

@MainActor
struct WalyAgentLoopTests {
    private let fixtures: [(String, [String])] = [
        (makeBoard, ["make_board"]),
        (designFlow, ["design_flow"]),
        (writeThenDesign, ["write_doc", "design_flow"]),
        (showSite, ["show_site"]),
        (makeRed, ["edit_element"]),
    ]

    @Test func recordedPlansDispatchThoseHandlers() async {
        for (json, tools) in fixtures {
            let plan = WalyStepPlan.parse(json: json)
            #expect(plan != nil)
            var dispatched: [String] = []
            let stop = await WalyAgentLoop.run(
                request: "request",
                snapshot: { "Project: Pocket Picnic" },
                plan: { _, _, _, _ in plan },
                perform: { step in
                    dispatched.append(step.tool)
                    return .ok("ok")
                },
                say: { _ in },
                stillWanted: { true }
            )
            #expect(dispatched == tools)
            #expect(stop.kind == .finished)
        }
    }

    @Test func aLookStopsTheBatchAndTheNextPlanSeesIt() async {
        var round = 0
        var dispatched: [String] = []
        let stop = await WalyAgentLoop.run(
            request: "onboarding",
            snapshot: { "Project: Pocket Picnic" },
            plan: { _, _, history, _ in
                round += 1
                if round == 1 {
                    return WalyStepPlan(say: "Reading the plan.", steps: [.readDoc(id: "doc"), .showSite], done: true)
                }
                #expect(history.first?.tool == "read_doc")
                #expect(history.first?.ok == true)
                #expect(history.first?.detail == "full text")
                return WalyStepPlan(say: nil, steps: [.showSite], done: true)
            },
            perform: { step in
                if case .readDoc = step { return .looked("full text") }
                dispatched.append(step.tool)
                return .ok("ok")
            },
            say: { _ in },
            stillWanted: { true }
        )
        #expect(dispatched == ["show_site"])
        #expect(round == 2)
        #expect(stop.kind == .finished)
    }

    @Test func aFailureIsReportedToTheNextRound() async {
        var round = 0
        let stop = await WalyAgentLoop.run(
            request: "fix it",
            snapshot: { "" },
            plan: { _, _, history, _ in
                round += 1
                if round == 1 {
                    return WalyStepPlan(say: nil, steps: [.editScreen(id: "missing", brief: "Bigger"), .showSite], done: true)
                }
                #expect(history.first?.ok == false)
                #expect(history.first?.detail == "Unknown screen missing.")
                return WalyStepPlan(say: nil, steps: [], done: true)
            },
            perform: { step in
                if case .editScreen = step { return .failed("Unknown screen missing.") }
                return .ok("ok")
            },
            say: { _ in },
            stillWanted: { true }
        )
        #expect(round == 2)
        #expect(stop.kind == .finished)
    }

    @Test func doneFalsePlansAgain() async {
        var round = 0
        var dispatched: [String] = []
        _ = await WalyAgentLoop.run(
            request: "both",
            snapshot: { "" },
            plan: { _, _, _, _ in
                round += 1
                if round == 1 { return WalyStepPlan(say: nil, steps: [.open(.docs)], done: false) }
                return WalyStepPlan(say: nil, steps: [.showSite], done: true)
            },
            perform: { step in
                dispatched.append(step.tool)
                return .ok("ok")
            },
            say: { _ in },
            stillWanted: { true }
        )
        #expect(dispatched == ["open", "show_site"])
    }

    @Test func askStopsBeforeLaterSteps() async {
        var dispatched: [String] = []
        let stop = await WalyAgentLoop.run(
            request: "which",
            snapshot: { "" },
            plan: { _, _, _, _ in
                WalyStepPlan(say: nil, steps: [.ask(question: "Which picnic?", answers: ["Park", "Beach"]), .showSite], done: false)
            },
            perform: { step in
                if case .ask(let question, let answers) = step {
                    return .asked(question: question, answers: answers)
                }
                dispatched.append(step.tool)
                return .ok("ok")
            },
            say: { _ in },
            stillWanted: { true }
        )
        #expect(dispatched.isEmpty)
        #expect(stop.kind == .waiting(question: "Which picnic?", answers: ["Park", "Beach"]))
    }

    @Test func theFirstPlanFailureIsATaskErrorAndLaterOnesStop() async {
        let failed = await WalyAgentLoop.run(
            request: "x", snapshot: { "" }, plan: { _, _, _, _ in nil },
            perform: { _ in .ok("ok") }, say: { _ in }, stillWanted: { true }
        )
        #expect(failed.kind == .taskFailed)

        var round = 0
        let later = await WalyAgentLoop.run(
            request: "x", snapshot: { "" },
            plan: { _, _, _, _ in
                round += 1
                if round == 1 { return WalyStepPlan(say: nil, steps: [.showSite], done: false) }
                return nil
            },
            perform: { _ in .ok("ok") }, say: { _ in }, stillWanted: { true }
        )
        #expect(later.kind == .finished)
        #expect(later.history.count == 1)
    }

    @Test func stopsWhenTheWorkIsNoLongerWanted() async {
        var wanted = true
        var dispatched: [String] = []
        let stop = await WalyAgentLoop.run(
            request: "x", snapshot: { "" },
            plan: { _, _, _, _ in WalyStepPlan(say: nil, steps: [.open(.canvas), .showSite], done: true) },
            perform: { step in
                dispatched.append(step.tool)
                wanted = false
                return .ok("ok")
            },
            say: { _ in },
            stillWanted: { wanted }
        )
        #expect(dispatched == ["open"])
        #expect(stop.kind == .cancelled)
    }

    @Test func twelveStepsAndSixRoundsAreTheCeiling() async {
        let many = WalyStepPlan(say: nil, steps: Array(repeating: .showSite, count: 12), done: false)
        var runs = 0
        let capped = await WalyAgentLoop.run(
            request: "x", snapshot: { "" },
            plan: { _, _, _, _ in
                runs += 1
                return many
            },
            perform: { _ in .ok("ok") }, say: { _ in }, stillWanted: { true }
        )
        #expect(runs == 1)
        #expect(capped.budget.steps == 12)

        var rounds = 0
        _ = await WalyAgentLoop.run(
            request: "x", snapshot: { "" },
            plan: { _, _, _, _ in
                rounds += 1
                return WalyStepPlan(say: nil, steps: [], done: false)
            },
            perform: { _ in .ok("ok") }, say: { _ in }, stillWanted: { true }
        )
        #expect(rounds == WalyAgentLoop.maxRounds)
    }

    @Test func aSinglePartWithAContentStepSkipsTheCheck() async {
        var calls = 0
        _ = await WalyAgentLoop.run(
            request: "show our colours and fonts on the canvas",
            snapshot: { "" },
            plan: { _, _, _, check in
                calls += 1
                #expect(check == nil)
                return WalyStepPlan(say: nil, steps: [.makeBoard(brief: "Colours and fonts.", title: "Colours")], done: true)
            },
            perform: { _ in .ok("ok") },
            say: { _ in },
            stillWanted: { true }
        )
        #expect(calls == 1)
    }

    @Test func aDroppedPartIsAddedByTheCheckRound() async {
        let request = "write a short doc about our colours, then show the design system on the canvas"
        var calls = 0
        var dispatched: [String] = []
        let stop = await WalyAgentLoop.run(
            request: request,
            snapshot: { "Project: Pocket Picnic" },
            plan: { _, _, history, check in
                calls += 1
                if calls == 1 {
                    #expect(check == nil)
                    return WalyStepPlan(say: nil, steps: [
                        .writeDoc(brief: "A short doc about the colours.", title: "Colours"),
                        .focus(target: "screen", id: "home"),
                    ], done: true)
                }
                #expect(check == WalyAgentLoop.completenessQuestion)
                #expect(history.map(\.tool) == ["write_doc", "focus"])
                return WalyStepPlan(say: nil, steps: [
                    .makeBoard(brief: "The design system.", title: "Design system"),
                ], done: true)
            },
            perform: { step in
                dispatched.append(step.tool)
                return .ok("ok")
            },
            say: { _ in },
            stillWanted: { true }
        )
        #expect(dispatched == ["write_doc", "focus", "make_board"])
        #expect(calls == 2)
        #expect(stop.kind == .finished)
        #expect(stop.budget.rounds == 2)
    }
}

struct WalyJobsTests {
    @Test func aDifferentTargetStartsWhileAnotherJobRuns() {
        var jobs = WalyJobs()
        _ = jobs.start(session: 1, title: "Plan A Picnic", tool: "design_flow",
                       targets: [WalyJobTarget(kind: .doc, id: "plan")], progress: "Planning…")
        #expect(jobs.admission(targets: [WalyJobTarget(kind: .doc, id: "Plan")]) == .wait(title: "Plan A Picnic"))
        #expect(jobs.admission(targets: [WalyJobTarget(kind: .screen, id: "home")]) == .start)
        #expect(jobs.blockingTitle(for: [WalyJobTarget(kind: .doc, id: "plan")]) == "Plan A Picnic")
    }

    @Test func anOverlappingRequestWaitsAndStartsWhenThatJobFinishes() {
        var jobs = WalyJobs()
        _ = jobs.start(session: 1, title: "Plan A Picnic", tool: "design_flow",
                       targets: [WalyJobTarget(kind: .doc, id: "plan")], progress: "Planning…")
        let queued = jobs.enqueue(session: 2, title: "Revise the plan", tool: "edit_doc",
                                  targets: [WalyJobTarget(kind: .doc, id: "plan")])
        #expect(jobs.waiting.map(\.title) == ["Revise the plan"])
        #expect(jobs.nextToStart() == nil)
        _ = jobs.finish(session: 1)
        #expect(jobs.nextToStart()?.id == queued.id)
        #expect(jobs.takeNextToStart()?.title == "Revise the plan")
        #expect(jobs.waiting.isEmpty)
        #expect(jobs.running.isEmpty)
    }

    @Test func theFourthJobWaitsUntilASlotOpens() {
        var jobs = WalyJobs()
        _ = jobs.start(session: 1, title: "Plan A Picnic", tool: "design_flow", targets: [WalyJobTarget(kind: .doc, id: "a")], progress: "Planning…")
        _ = jobs.start(session: 2, title: "Fonts", tool: "make_board", targets: [], progress: "Making…")
        _ = jobs.start(session: 3, title: "A sketch", tool: "draw", targets: [], progress: "Drawing…")
        #expect(jobs.start(session: 4, title: "Home", tool: "edit_screen",
                           targets: [WalyJobTarget(kind: .screen, id: "home")], progress: "Updating…") == nil)
        #expect(jobs.admission(targets: [WalyJobTarget(kind: .screen, id: "home")]) == .wait(title: "Plan A Picnic"))
        let queued = jobs.enqueue(session: 4, title: "Home", tool: "edit_screen",
                                  targets: [WalyJobTarget(kind: .screen, id: "home")])
        #expect(jobs.nextToStart() == nil)
        _ = jobs.finish(session: 1)
        #expect(jobs.nextToStart()?.id == queued.id)
    }

    @Test func escCancelsOnlyTheFocusedJob() {
        var jobs = WalyJobs()
        _ = jobs.start(session: 1, title: "Plan A Picnic", tool: "design_flow",
                       targets: [WalyJobTarget(kind: .doc, id: "plan")], progress: "Planning…")
        _ = jobs.start(session: 2, title: "Fonts", tool: "make_board", targets: [], progress: "Making…")
        _ = jobs.enqueue(session: 1, title: "Revise the plan", tool: "edit_doc",
                         targets: [WalyJobTarget(kind: .doc, id: "plan")])
        let cancelled = jobs.cancel(session: 1)
        #expect(cancelled?.title == "Plan A Picnic")
        #expect(jobs.running.map(\.title) == ["Fonts"])
        #expect(jobs.waiting.isEmpty)
    }

    @Test func theSnapshotListsRunningJobs() {
        var jobs = WalyJobs()
        _ = jobs.start(session: 1, title: "Plan A Picnic", tool: "design_flow",
                       targets: [WalyJobTarget(kind: .doc, id: "plan")], progress: "Planning…")
        _ = jobs.start(session: 2, title: "Fonts", tool: "make_board", targets: [], progress: "Making…")
        #expect(jobs.snapshotLine() == "Running: Plan A Picnic (design_flow), Fonts (make_board).")
        #expect(WalyJobs().snapshotLine() == "")
    }

    @Test func planningBecomesTheBuildOnTheSameChip() {
        var jobs = WalyJobs()
        let id = jobs.start(session: 1, title: WalyJobs.planningTitle(for: "plan the picnic"), tool: "plan",
                            targets: [], progress: WalyJobs.planningProgress)
        let again = jobs.start(session: 1, title: "Picnic", tool: "design_flow",
                               targets: [WalyJobTarget(kind: .doc, id: "plan")], progress: "Designing…")
        #expect(id == again)
        #expect(jobs.running.count == 1)
        #expect(jobs.running.first?.tool == "design_flow")
        #expect(jobs.running.first?.progress == "Designing…")
        #expect(jobs.beside(1).isEmpty)
        #expect(jobs.beside(2).map(\.title) == ["Picnic"])
        let long = String(repeating: "a", count: 50)
        #expect(WalyJobs.planningTitle(for: long).count == 42)
        #expect(WalyJobs.planningTitle(for: long).hasSuffix("…"))
        #expect(WalyJobs.planningTitle(for: "  ") == WalyJobs.planningProgress)
    }
}

struct WalyStepInstructionTests {
    @Test func shrinksUntilTheTaskInstructionFits() {
        let text = WalyStepInstruction.encode(
            request: "show the site",
            snapshot: String(repeating: "s", count: 16_000),
            history: [WalyStepRecord(tool: "read_doc", ok: true, detail: String(repeating: "d", count: 12_000))]
        )
        #expect(text.utf16.count <= WalyStepInstruction.maxCharacters)
        #expect(text.contains("show the site"))
        let question = "Has every part of the request been done? If not, return only the missing steps; if yes, return no steps and done=true."
        let checked = WalyStepInstruction.encode(request: "write a doc, then show the board", snapshot: "Project: Picnic",
                                                 history: [], check: question)
        #expect(checked.contains(question))
        #expect(!text.contains("Has every part"))
    }
}

@MainActor
struct WalyRecentMemoryTests {
    @Test func keepsTheLastThreeAndReplacesTheSameRequest() {
        let memory = WalyRecentMemory()
        memory.record(projectID: "p", request: "one", did: "open")
        memory.record(projectID: "p", request: "two", did: "draw")
        memory.record(projectID: "p", request: "three", did: "say")
        memory.record(projectID: "p", request: "four", did: "show_site")
        #expect(memory.recent(projectID: "p").map(\.request) == ["two", "three", "four"])
        memory.record(projectID: "p", request: "four", did: "show_site, say")
        #expect(memory.recent(projectID: "p").map(\.did) == ["draw", "say", "show_site, say"])
        #expect(memory.recent(projectID: "other").isEmpty)
    }
}

struct WalyResultSummaryTests {
    @Test func aNewScreenAndOptionsSayWhatWasAdded() {
        let screen = WalyResultSummary.record(step: .createScreen(brief: "Trail alerts.", title: "Notifications"), ok: true, note: "")
        #expect(WalyResultSummary.message(for: [screen]) == WalyResultMessage(text: "Added Notifications to Canvas", focus: .canvas))
        let options = WalyResultSummary.record(step: .variations(id: "login", brief: "Three options.", count: 3), ok: true,
                                               note: WalyStepNote("", name: "Login", focus: .canvas))
        #expect(WalyResultSummary.message(for: [options])?.text == "Added 3 options for Login to Canvas")
        let failed = WalyResultSummary.record(step: .variations(id: "login", brief: "Three options.", count: 3), ok: false,
                                              note: WalyStepNote("The design couldn’t be started. Try again.", name: "Login"))
        #expect(WalyResultSummary.message(for: [failed])?.text
                == "Couldn't add 3 options for Login, Three options: The design couldn’t be started. Try again")
    }

    @Test func aFinishedStepTellsThePlannerItsOutcome() {
        let edit = WalyResultSummary.record(step: .editScreen(id: "home", brief: "Make the title bigger."), ok: true,
                                            note: WalyStepNote("", name: "Home"))
        #expect(edit.detail == "Updated Home: title bigger")
        let site = WalyResultSummary.record(step: .showSite, ok: true, note: WalyStepNote(WalyResultSummary.siteNotRunning))
        #expect(site.detail == WalyResultSummary.siteNotRunning)
        #expect(WalyResultSummary.message(for: [site])?.text == "The site isn't running yet")
    }

    @Test func anEditNamesTheScreenAndTheChange() {
        let record = WalyResultSummary.record(
            step: .editScreen(id: "choose-your-vibe", brief: "Add a new button 'Pick my vibe' and a new heading"),
            ok: true,
            note: WalyStepNote("saved", name: "Choose Your Vibe", focus: .screen("screen-1"))
        )
        #expect(record.gist == "new button 'Pick my vibe' and a new heading")
        let message = WalyResultSummary.message(for: [record])
        #expect(message?.text == "Updated Choose Your Vibe: new button 'Pick my vibe' and a new heading")
        #expect(message?.focus == .screen("screen-1"))
    }

    @Test func aBoardSaysItWasAddedToCanvas() {
        let record = WalyResultSummary.record(
            step: .makeBoard(brief: "Show the design system as one visual board.", title: "Design system"),
            ok: true,
            note: "saved"
        )
        #expect(WalyResultSummary.message(for: [record]) == WalyResultMessage(
            text: "Added Design system to Canvas", focus: .canvas
        ))
    }

    @Test func aFailureNamesTheReason() {
        let record = WalyStepRecord(tool: "edit_screen", ok: false, detail: "Another update took priority.",
                                   name: "Choose Your Vibe", gist: "a new button", focus: .screen("screen-1"))
        #expect(WalyResultSummary.message(for: [record])?.text
                == "Couldn't update Choose Your Vibe, a new button: Another update took priority")
        #expect(WalyResultSummary.message(for: [record])?.focus == .screen("screen-1"))
    }

    @Test func aFailureIsKeptBesideALaterSuccess() {
        let failed = WalyStepRecord(tool: "edit_screen", ok: false, detail: "Another update took priority.",
                                    name: "Choose Your Vibe", focus: .screen("screen-1"))
        let added = WalyStepRecord(tool: "make_board", ok: true, detail: "ok", name: "Design system", focus: .canvas)
        let message = WalyResultSummary.message(for: [failed, added])
        #expect(message?.text == "Couldn't update Choose Your Vibe: Another update took priority. Added Design system to Canvas")
        #expect(message?.focus == .canvas)
    }

    @Test func theSameFailureIsSaidOnce() {
        let failed = WalyStepRecord(tool: "edit_screen", ok: false, detail: "The design couldn’t be started.",
                                    name: "Login", gist: "it dark", focus: .screen("login"))
        let again = WalyStepRecord(tool: "edit_screen", ok: false, detail: "The design couldn’t be started.",
                                   name: "Login", gist: "it dark", focus: .screen("login"))
        #expect(WalyResultSummary.message(for: [failed, again])?.text
                == "Couldn't update Login, it dark: The design couldn’t be started")
    }

    @Test func twoDifferentFailuresOnTheSameScreenAreBothNamed() {
        let dark = WalyStepRecord(tool: "edit_screen", ok: false, detail: "The design couldn’t be started.",
                                  name: "Home", gist: "it dark", focus: .screen("home"))
        let search = WalyStepRecord(tool: "edit_screen", ok: false, detail: "The design couldn’t be started.",
                                    name: "Home", gist: "search bar", focus: .screen("home"))
        let text = WalyResultSummary.message(for: [dark, dark, search, search])?.text ?? ""
        #expect(text.contains("Couldn't update Home"))
        #expect(text.localizedCaseInsensitiveContains("dark"))
        #expect(text.localizedCaseInsensitiveContains("search"))
    }

    @Test func anAnswerBesideWorkStaysInTheResult() {
        let edited = WalyResultSummary.record(step: .editScreen(id: "home", brief: "Make it dark."), ok: true,
                                              note: WalyStepNote("", name: "Home", focus: .screen("home")))
        let answer = WalyStepRecord(tool: "say", ok: true, detail: "We launch on 14 February.")
        #expect(WalyResultSummary.message(for: [edited, answer])?.text
                == "Updated Home: it dark. We launch on 14 February.")
        let cannot = WalyStepRecord(tool: "say", ok: true, detail: "I can't set reminders.")
        #expect(WalyResultSummary.message(for: [edited, cannot])?.text.contains("I can't set reminders.") == true)
    }

    @Test func openingAPaneIsLeftOutWhenSomethingChanged() {
        let opened = WalyResultSummary.record(step: .open(.canvas), ok: true, note: "Opened Canvas")
        let edited = WalyResultSummary.record(
            step: .editScreen(id: "home", brief: "Add a new heading"),
            ok: true,
            note: WalyStepNote("saved", name: "Home", focus: .screen("home"))
        )
        #expect(WalyResultSummary.message(for: [opened, edited])?.text == "Updated Home: new heading")
        #expect(WalyResultSummary.message(for: [opened]) == WalyResultMessage(text: "Opened Canvas", focus: .canvas))
    }

    @Test func aLookOnItsOwnSaysNothing() {
        #expect(WalyResultSummary.message(for: []) == nil)
        let read = WalyStepRecord(tool: "read_doc", ok: true, detail: "The plan.")
        #expect(WalyResultSummary.message(for: [read]) == nil)
        #expect(WalyResultSummary.lifetime == .seconds(6))
    }

    @Test func twoChangesAreBothNamed() {
        let doc = WalyResultSummary.record(
            step: .writeDoc(brief: "A short doc about the colours.", title: "Colours"),
            ok: true,
            note: "wrote"
        )
        let board = WalyResultSummary.record(
            step: .makeBoard(brief: "Show the design system.", title: "Design system"),
            ok: true,
            note: "made"
        )
        #expect(WalyResultSummary.message(for: [doc, board])?.text == "Added Colours to Docs. Added Design system to Canvas")
        #expect(WalyResultSummary.message(for: [doc, board])?.focus == .canvas)
    }
}

@MainActor
struct WalyResultHistoryTests {
    @Test func aSilentPlanStillKeepsTheBriefForTheResult() async {
        let stop = await WalyAgentLoop.run(
            request: "update choose your vibe",
            snapshot: { "" },
            plan: { _, _, _, _ in
                WalyStepPlan(say: nil, steps: [
                    .editScreen(id: "choose-your-vibe", brief: "Add a new button 'Pick my vibe' and a new heading"),
                ], done: true)
            },
            perform: { _ in .ok("saved") },
            say: { _ in },
            stillWanted: { true }
        )
        #expect(WalyResultSummary.message(for: stop.history)?.text
                == "Updated choose-your-vibe: new button 'Pick my vibe' and a new heading")
        #expect(WalyResultSummary.message(for: stop.history)?.focus == .screen("choose-your-vibe"))
    }

    @Test func aFailedStepIsSaidEvenWhenThePlanSaidNothing() async {
        var calls = 0
        let stop = await WalyAgentLoop.run(
            request: "update choose your vibe",
            snapshot: { "" },
            plan: { _, _, _, _ in
                calls += 1
                if calls == 1 {
                    return WalyStepPlan(say: nil, steps: [
                        .editScreen(id: "choose-your-vibe", brief: "Add a new heading"),
                    ], done: true)
                }
                return WalyStepPlan(say: nil, steps: [], done: true)
            },
            perform: { _ in .failed("Another update took priority.") },
            say: { _ in },
            stillWanted: { true }
        )
        #expect(WalyResultSummary.containsFailure(stop.history))
        #expect(WalyResultSummary.message(for: stop.history)?.text
                == "Couldn't update choose-your-vibe, new heading: Another update took priority")
    }
}

private let makeBoard = #"{"say":"I'll put your colours and fonts on the canvas.","steps":[{"tool":"make_board","brief":"Show the project's colours and fonts as one visual board.","title":"Colours and fonts"}],"done":true}"#
private let designFlow = #"{"say":"I'll plan onboarding.","steps":[{"tool":"design_flow","brief":"A proper onboarding flow.","title":"Onboarding","docIds":["doc-picnic"],"reuseKeys":["choose-your-vibe"],"endOn":"home"}],"done":true}"#
private let writeThenDesign = #"{"say":"I'll write the plan, then design the flow.","steps":[{"tool":"write_doc","brief":"A plan.","title":"Picnic plan"},{"tool":"design_flow","brief":"The flow.","title":"Picnic","docIds":[],"reuseKeys":[],"endOn":null}],"done":true}"#
private let showSite = #"{"say":"I'll open the site.","steps":[{"tool":"show_site"}],"done":true}"#
private let makeRed = ##"{"say":"I'll make that red.","steps":[{"tool":"edit_element","edit":{"kind":"color","value":"#ef4444","snippet":null,"position":null}}],"done":true}"##
