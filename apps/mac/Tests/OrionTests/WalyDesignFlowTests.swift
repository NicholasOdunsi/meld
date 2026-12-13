import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct WalyDesignFlowTests {
    private final class Bubbles { var texts: [String] = [] }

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

    @Test func anUnrelatedFlowLeavesTheDocOut() {
        #expect(WalyDesign.planDoc("Design a checkout flow", docTitle: "Hiring", docText: "Interview loop", docsFocused: false) == nil)
        #expect(WalyDesign.planDoc("Design this", docTitle: nil, docText: "Step one", docsFocused: true)
                == WalyDesign.PlanDoc(title: "Untitled", text: "Step one"))
        #expect(WalyDesign.planDoc("Design from the doc", docTitle: "Plan", docText: "   ", docsFocused: true) == nil)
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
        let model = frame.workspace(for: "p1")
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

    @Test func aPlanThatFailsSaysSoAndAddsNothing() async throws {
        let (frame, commander) = try connectedFrame()
        let model = frame.workspace(for: "p1")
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
