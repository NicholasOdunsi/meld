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
}

struct WalyStepPlanTests {
    @Test func parsesTheRecordedPlans() throws {
        let plans = [
            (#"{"say":"I'll put your colours and fonts on the canvas.","steps":[{"tool":"make_board","brief":"Show the project's colours and fonts as one visual board.","title":"Colours and fonts"}],"done":true}"#, ["make_board"]),
            (#"{"say":"I'll plan onboarding.","steps":[{"tool":"design_flow","brief":"A proper onboarding flow.","title":"Onboarding","docIds":["doc-picnic"],"reuseKeys":["choose-your-vibe"],"endOn":"home"}],"done":true}"#, ["design_flow"]),
            (#"{"say":"I'll write the plan, then design the flow.","steps":[{"tool":"write_doc","brief":"A plan.","title":"Picnic plan"},{"tool":"design_flow","brief":"The flow.","title":"Picnic","docIds":[],"reuseKeys":[],"endOn":null}],"done":true}"#, ["write_doc", "design_flow"]),
            (#"{"say":"I'll open the site.","steps":[{"tool":"show_site"}],"done":true}"#, ["show_site"]),
            (##"{"say":"I'll make that red.","steps":[{"tool":"edit_element","edit":{"kind":"color","value":"#ef4444","snippet":null,"position":null}}],"done":true}"##, ["edit_element"]),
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
                plan: { _, _, _ in plan },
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
            plan: { _, _, history in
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
            plan: { _, _, history in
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
            plan: { _, _, _ in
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
            plan: { _, _, _ in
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
            request: "x", snapshot: { "" }, plan: { _, _, _ in nil },
            perform: { _ in .ok("ok") }, say: { _ in }, stillWanted: { true }
        )
        #expect(failed.kind == .taskFailed)

        var round = 0
        let later = await WalyAgentLoop.run(
            request: "x", snapshot: { "" },
            plan: { _, _, _ in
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
            plan: { _, _, _ in WalyStepPlan(say: nil, steps: [.open(.canvas), .showSite], done: true) },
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
            plan: { _, _, _ in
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
            plan: { _, _, _ in
                rounds += 1
                return WalyStepPlan(say: nil, steps: [], done: false)
            },
            perform: { _ in .ok("ok") }, say: { _ in }, stillWanted: { true }
        )
        #expect(rounds == WalyAgentLoop.maxRounds)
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

private let makeBoard = #"{"say":"I'll put your colours and fonts on the canvas.","steps":[{"tool":"make_board","brief":"Show the project's colours and fonts as one visual board.","title":"Colours and fonts"}],"done":true}"#
private let designFlow = #"{"say":"I'll plan onboarding.","steps":[{"tool":"design_flow","brief":"A proper onboarding flow.","title":"Onboarding","docIds":["doc-picnic"],"reuseKeys":["choose-your-vibe"],"endOn":"home"}],"done":true}"#
private let writeThenDesign = #"{"say":"I'll write the plan, then design the flow.","steps":[{"tool":"write_doc","brief":"A plan.","title":"Picnic plan"},{"tool":"design_flow","brief":"The flow.","title":"Picnic","docIds":[],"reuseKeys":[],"endOn":null}],"done":true}"#
private let showSite = #"{"say":"I'll open the site.","steps":[{"tool":"show_site"}],"done":true}"#
private let makeRed = ##"{"say":"I'll make that red.","steps":[{"tool":"edit_element","edit":{"kind":"color","value":"#ef4444","snippet":null,"position":null}}],"done":true}"##
