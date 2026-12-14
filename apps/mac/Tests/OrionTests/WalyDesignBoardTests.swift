import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct WalyDesignBoardTests {
    @Test func labelsReadLikeTheBubble() {
        #expect(WalyDesign.boardMakingText("Design system") == "Making Design system…")
        #expect(WalyDesign.boardAddedText("Design system") == "Added Design system to Canvas")
        #expect(WalyDesign.boardMakingText("  ") == "Making Board…")
        #expect(WalyDesign.boardAddedText(nil) == "Added Board to Canvas")
    }

    @Test func theInstructionIsOneWideBoardForWhateverTheChooserDescribes() {
        let mood = WalyDesign.boardInstruction(
            "Make a mood board", brief: "Calm picnic images and words.",
            docTitle: "Hiring", docText: "Interview loop", docsFocused: false)
        let journey = WalyDesign.boardInstruction(
            "Lay out the user journey", brief: "The steps from invite to picnic.",
            docTitle: "Hiring", docText: "Interview loop", docsFocused: false)
        let system = WalyDesign.boardInstruction(
            "Show our colours and fonts on canvas", brief: "The colour palette and the fonts.",
            docTitle: "Hiring", docText: "Interview loop", docsFocused: false)
        for text in [mood, journey, system] {
            #expect(text.contains("ONE wide board"))
            #expect(text.contains("screenKey"))
            #expect(text.contains("board-"))
            #expect(text.contains("Do not build app screens"))
            #expect(!text.contains("Interview loop"))
            #expect(!text.contains("type scale"))
            #expect(!text.contains("primary button"))
        }
        #expect(mood.contains("Calm picnic images and words."))
        #expect(mood.contains("Make a mood board"))
        #expect(journey.contains("The steps from invite to picnic."))
        #expect(system.contains("The colour palette and the fonts."))
        #expect(!mood.contains("The steps from invite to picnic."))
        #expect(!journey.contains("Calm picnic images and words."))
    }

    @Test func anOpenDocIsIncludedByTheSameRuleAsAScreenBrief() {
        let asked = WalyDesign.boardInstruction(
            "Based on this flow, spill out our colors and fonts",
            brief: "A style board of the colours and fonts.",
            docTitle: "Pocket Picnic App Plan",
            docText: "Playful, warm colours and rounded buttons.",
            docsFocused: false)
        #expect(asked.contains("Pocket Picnic App Plan"))
        #expect(asked.contains("rounded buttons"))
        #expect(asked.contains("spill out our colors and fonts"))

        let focused = WalyDesign.boardInstruction(
            "Show this", brief: "A journey map.", docTitle: "Plan", docText: "Step one", docsFocused: true)
        #expect(focused.contains("Step one"))
        #expect(focused.contains("A journey map."))

        let blank = WalyDesign.boardInstruction(
            "Show colours", brief: "Palette.", docTitle: "Plan", docText: "   ", docsFocused: true)
        #expect(!blank.contains("Base the board"))
    }

    @Test func aLongDocIsCutSoTheBoardRuleStays() {
        let text = WalyDesign.boardInstruction(
            "Show our colours based on the plan", brief: "The colour palette and fonts.",
            docTitle: "Picnic", docText: "START " + String(repeating: "word ", count: 2_000) + "END",
            docsFocused: false)
        #expect(text.count == 4_000)
        #expect(text.hasPrefix("Make ONE wide board"))
        #expect(text.contains("Do not build app screens"))
        #expect(text.contains("The colour palette and fonts."))
        #expect(text.contains("START"))
        #expect(text.contains("Picnic"))
        #expect(!text.hasSuffix("END"))
    }

    @Test func walyLaysOutOneBoardFromTheScreenGeneratorAndFocusesIt() async throws {
        let (frame, commander) = try connectedFrame()
        let root = FileManager.default.temporaryDirectory.appending(path: "waly-board-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = WorkspaceModel(projectID: "p1", docStore: WorkspaceDocStore(root: root))
        #expect(model.docs.create(WorkspaceDoc(title: "Pocket Picnic App Plan", body: "Playful, warm colours and rounded buttons.")))
        model.focused = .docs
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        let bubbles = Bubbles()
        commander.onDesignCall = { [weak waly] _ in bubbles.texts.append(waly?.reply?.text ?? "") }
        commander.designReplies = [
            .queued("task-1"),
            .ready(screenID: "screen-1", promoted: true, versionID: nil),
        ]
        let request = "Based on this flow, spill out our colors and fonts"
        let brief = "A style board of the colours and fonts."
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDesign.board(request, title: "Design system", brief: brief, roomID: "main",
                               frame: frame, model: model, waly: waly, session: waly.session, poll: .zero)
        let sent = commander.designCalls.first?["instruction"] as? String
        #expect(sent == WalyDesign.boardInstruction(request, brief: brief, docTitle: "Pocket Picnic App Plan",
                                                   docText: "Playful, warm colours and rounded buttons.", docsFocused: true))
        #expect(sent?.contains("Do not build app screens") == true)
        #expect(sent?.contains(brief) == true)
        #expect(sent?.contains("rounded buttons") == true)
        #expect(commander.designCalls.first?["name"] as? String == "Design system")
        #expect(commander.designCalls.first?["screenId"] is NSNull)
        #expect(commander.designCalls.dropFirst().allSatisfy { $0["taskId"] as? String == "task-1" })
        #expect(commander.flowCalls.isEmpty)
        #expect(bubbles.texts.contains { $0.hasPrefix("Making Design system…") })
        #expect(model.panes.tools.contains(.canvas))
        #expect(frame.workspaceScreenFocus?.screenID == "screen-1")
        #expect(waly.reply?.text == "Added Design system to Canvas")
        #expect(waly.state == .done)
    }

    @Test func aBoardThatFailsSaysSoAndAddsNothing() async throws {
        let (frame, commander) = try connectedFrame()
        let model = frame.workspace(for: "p1")
        let waly = WalyController(listener: FakeListener(), cursor: { _ in })
        commander.designReplies = [.failed("The design couldn’t be finished. Check your connected agent and try again.")]
        waly.apply(.tap)
        waly.apply(.tap)
        await WalyDesign.board("Make a mood board", title: "Mood", brief: "Calm picnic images.", roomID: "main",
                               frame: frame, model: model, waly: waly, session: waly.session, poll: .zero)
        #expect(waly.reply?.text == "The design couldn’t be finished. Check your connected agent and try again.")
        #expect(frame.workspaceScreenFocus?.screenID == nil)
        #expect(commander.flowCalls.isEmpty)
    }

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
}
