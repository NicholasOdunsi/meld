import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct WalyDesignFlowTests {
    private final class Bubbles { var texts: [String] = [] }

    private func isolatedWorkspace() -> (WorkspaceModel, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "waly-flow-\(UUID().uuidString)", directoryHint: .isDirectory)
        return (WorkspaceModel(projectID: "p1", docStore: WorkspaceDocStore(root: root)), root)
    }

    private func connectedFrame() throws -> (FrameModel, FakeFrameCommander) {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(
            workspaceID: "ws", path: "/ws/rooms/main",
            projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
            tabs: [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")],
            hasTasteUpdates: false))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        return (frame, commander)
    }

    @Test func aFlowPlanReadsUpToTwelveThousandCharactersOfTheDoc() throws {
        let doc = try #require(WalyDesign.planDoc("Design the onboarding flow based on my doc", docTitle: " Plan ",
                                                  docText: String(repeating: "a", count: 20_000), docsFocused: false))
        #expect(doc.title == "Plan")
        #expect(doc.text.count == WalyDesign.planDocLimit)
        #expect(WalyDesign.planDocLimit == 12_000)
    }

    @Test func anUnrelatedFlowLeavesTheOpenDocOutUntilAProjectDocFits() {
        #expect(WalyDesign.planDoc("Design a checkout flow", docTitle: "Hiring", docText: "Interview loop", docsFocused: false) == nil)
        #expect(WalyDesign.planDoc("Design this", docTitle: nil, docText: "Step one", docsFocused: true)
                == WalyDesign.PlanDoc(title: "Untitled", text: "Step one"))
        #expect(WalyDesign.planDoc("Design from the doc", docTitle: "Plan", docText: "   ", docsFocused: true) == nil)
    }

    @Test func anOpenDocWinsOverACloserProjectDoc() {
        let chosen = WalyDesign.planDoc(
            "Design this", docTitle: "Scratch", docText: "Open text", docsFocused: true,
            projectDocs: [.init(title: "Onboarding plan", text: "1. Welcome", updatedAt: Date())])
        #expect(chosen == WalyDesign.PlanDoc(title: "Scratch", text: "Open text"))
    }

    @Test func theTitleThatMatchesTheRequestBeatsANewerDoc() {
        let older = Date(timeIntervalSince1970: 1_000)
        let newer = Date(timeIntervalSince1970: 2_000)
        let chosen = WalyDesign.planDoc(
            "Can you do a proper onboarding flow for this app",
            docTitle: nil, docText: nil, docsFocused: false,
            projectDocs: [
                .init(title: "Hiring notes", text: "Interview loop", updatedAt: newer),
                .init(title: "Onboarding plan", text: "1. Welcome 2. Choose a vibe", updatedAt: older),
            ])
        #expect(chosen == WalyDesign.PlanDoc(title: "Onboarding plan", text: "1. Welcome 2. Choose a vibe"))
    }

    @Test func withoutATitleMatchTheNewestDocIsThePlan() {
        let older = Date(timeIntervalSince1970: 1_000)
        let newer = Date(timeIntervalSince1970: 2_000)
        let chosen = WalyDesign.planDoc(
            "Can you do a proper onboarding flow for this app",
            docTitle: "Ignored", docText: "Not sent", docsFocused: false,
            projectDocs: [
                .init(title: "Pocket Picnic App Plan", text: "Welcome, then a vibe, then home", updatedAt: older),
                .init(title: "Meeting notes", text: "Bring a blanket", updatedAt: newer),
                .init(title: "Empty", text: "   ", updatedAt: newer),
            ])
        #expect(chosen == WalyDesign.PlanDoc(title: "Meeting notes", text: "Bring a blanket"))
    }

    @Test func aFallbackDocStopsAtThePlanLimit() {
        let chosen = WalyDesign.planDoc(
            "Design an onboarding flow", docTitle: nil, docText: nil, docsFocused: false,
            projectDocs: [.init(title: "Onboarding", text: String(repeating: "a", count: 20_000))])
        #expect(chosen?.text.count == WalyDesign.planDocLimit)
    }

    @Test func progressReadsLikeTheSpec() {
        #expect(WalyDesign.planningText("Onboarding") == "Planning Onboarding…")
        #expect(WalyDesign.planningText(nil) == "Planning your flow…")
        #expect(WalyDesign.designingText(ready: 2, total: 7) == "Designing 7 screens… (2 of 7 ready)")
        #expect(WalyDesign.designingText(ready: 0, total: 1) == "Designing 1 screen… (0 of 1 ready)")
        #expect(WalyDesign.addedText(name: "Onboarding", built: 7, total: 7) == "Added Onboarding to Canvas")
        #expect(WalyDesign.addedText(name: "Onboarding", built: 5, total: 7) == "Added Onboarding to Canvas (5 of 7 built)")
    }

    @Test func walyPlansThenBuildsAFlowAndFocusesIt() async throws {
        let (frame, commander) = try connectedFrame()
        let (model, root) = isolatedWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let bubbles = Bubbles()
        commander.onFlowCall = { [weak waly] _ in bubbles.texts.append(waly?.reply?.text ?? "") }
        commander.flowReplies = [
            .queued(flowID: "f1", taskID: "t1"),
            .planning,
            .building(name: "Onboarding", ready: 2, total: 7),
            .ready(flowID: "f1", name: "Onboarding", screenIDs: ["s1", "s2", "s3", "s4", "s5", "s6", "s7"], total: 7),
        ]
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDesign.generate("Design an onboarding flow", title: "Onboarding", screen: nil, roomID: "main",
                                  frame: frame, model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(commander.flowCalls.first?["instruction"] as? String == "Design an onboarding flow")
        #expect(commander.flowCalls.first?["docText"] is NSNull)
        #expect(commander.flowCalls.dropFirst().allSatisfy { $0["flowId"] as? String == "f1" })
        #expect(bubbles.texts.contains { $0.hasPrefix("Planning Onboarding…") })
        #expect(bubbles.texts.contains { $0.hasPrefix("Designing 7 screens… (2 of 7 ready)") })
        #expect(commander.designCalls.isEmpty)
        #expect(model.panes.tools.contains(.canvas))
        #expect(frame.workspaceScreenFocus?.screenID == "s1")
        #expect(waly.reply?.text == "Added Onboarding to Canvas")
        #expect(waly.state == .done)
    }

    @Test func addingAButtonToAnExistingScreenSaysSo() async throws {
        let (frame, commander) = try connectedFrame()
        let (model, root) = isolatedWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let bubbles = Bubbles()
        commander.onFlowCall = { [weak waly] _ in bubbles.texts.append(waly?.reply?.text ?? "") }
        commander.flowReplies = [
            .queued(flowID: "f1", taskID: "t1"),
            .addingButton(name: "Plan A Picnic", ready: 4, total: 4, detail: "Adding the Plan A Picnic button to Home…"),
            .ready(flowID: "f1", name: "Plan A Picnic", screenIDs: ["s1"], total: 4),
        ]
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDesign.generate("Plan a picnic", title: "Plan A Picnic", screen: nil, roomID: "main",
                                  frame: frame, model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(bubbles.texts.contains { $0.hasPrefix("Adding the Plan A Picnic button to Home…") })
    }

    @Test func aFlowUsesTheProjectsPlanWhenNoDocIsOpen() async throws {
        let (frame, commander) = try connectedFrame()
        let (model, root) = isolatedWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(model.docs.create(WorkspaceDoc(title: "Pocket Picnic App Plan", body: "1. Welcome\n2. Choose a vibe\n3. Home")))
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        commander.flowReplies = [
            .queued(flowID: "f1", taskID: "t1"),
            .ready(flowID: "f1", name: "Onboarding", screenIDs: ["s1"], total: 1),
        ]
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDesign.generate(
            "Can you do a proper onboarding flow for this app, so users know what they are meant to do?",
            title: "Onboarding", screen: nil, roomID: "main",
            frame: frame, model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(commander.flowCalls.first?["docTitle"] as? String == "Pocket Picnic App Plan")
        #expect(commander.flowCalls.first?["docText"] as? String == "1. Welcome\n2. Choose a vibe\n3. Home")
    }

    @Test func aPlanThatFailsSaysSoAndAddsNothing() async throws {
        let (frame, commander) = try connectedFrame()
        let (model, root) = isolatedWorkspace()
        defer { try? FileManager.default.removeItem(at: root) }
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        commander.flowReplies = [.queued(flowID: "f1", taskID: "t1"), .failed("I couldn't plan that flow. Try again.")]
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDesign.generate("Design an onboarding flow", title: "Onboarding", screen: nil, roomID: "main",
                                  frame: frame, model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(waly.reply?.text == "I couldn't plan that flow. Try again.")
        #expect(frame.workspaceScreenFocus?.screenID == nil)
    }
}
