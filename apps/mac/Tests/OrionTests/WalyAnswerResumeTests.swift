import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct WalyAnswerResumeTests {
    /// Every answer button resumes with the finished work, not only the first two.
    @Test(arguments: [0, 1, 2, 3])
    func anAnsweredQuestionDoesNotRepeatFinishedWork(answer: Int) async throws {
        let frame = FrameModel()
        let commander = FakeFrameCommander()
        frame.commander = commander
        frame.update(FrameSnapshot(workspaceID: "ws", path: "/ws/rooms/main",
                                   projects: [FrameProject(id: "p1", name: "Orion", icon: "rocket", color: "teal")],
                                   tabs: [FrameTab(id: "main", projectID: "p1", name: "Main", createdAt: "1")],
                                   hasTasteUpdates: false))
        frame.updateStream(try #require(StreamSnapshot.decode([
            "roomId": "main", "projectId": "p1", "currentUserName": "Ada", "send": ["canSend": true],
        ])))
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        waly.apply(.tap)
        waly.apply(.tap)

        let add = WalyAgentStep.createScreen(brief: "A pricing page", title: "Pricing")
        commander.stepReplies = [
            WalyStepPlan(say: nil, steps: [add, .ask(question: "Which colour?", answers: ["Blue", "Red", "Green", "Black"])],
                         done: false),
            // The planner repeats the step it already ran.
            WalyStepPlan(say: nil, steps: [add], done: true),
        ]
        let design: [WalyDesignStatus] = [.queued("task"), .ready(screenID: "s1", promoted: true, versionID: "v1")]
        commander.designReplies = design + design

        _ = await WalyAgent.run(request: "Add a pricing screen", session: waly.session, roomID: "main",
                                projectID: "p1", frame: frame, model: model, waly: waly, circles: [],
                                pointedAt: nil, marks: [], memory: WalyRecentMemory())
        let started = { commander.designCalls.filter { $0["instruction"] != nil }.count }
        #expect(started() == 1)

        try #require(waly.prompt).answers[answer].choose()
        await waly.settle()

        #expect(commander.stepReplies.isEmpty)
        #expect(started() == 1)
    }
}
