import Testing
import OrionAppCore
@testable import Orion

@MainActor
struct WorkspaceModelTests {
    @Test func flashesInsteadOfReopening() {
        let model = WorkspaceModel()
        model.request(.docs)
        model.request(.docs)
        #expect(model.flashing == .docs)
        #expect(model.panes.tools == [.docs])
        model.request(.canvas); model.request(.browser); model.request(.terminal)
        #expect(model.panes.tools == [.docs, .canvas, .browser, .terminal])
        model.close(.docs)
        model.request(.docs)
        #expect(model.panes.tools == [.canvas, .browser, .terminal, .docs])
    }

    @Test func closingTheFocusedPaneClearsFocus() {
        let model = WorkspaceModel()
        model.request(.docs)
        model.focused = .docs
        model.close(.docs)
        #expect(model.focused == nil)
    }

    @Test func artExistsForEveryTool() {
        for tool in WorkspaceTool.allCases { #expect(WorkspaceArt.image(WorkspaceArt.tool(tool)) != nil) }
        #expect(WorkspaceArt.image(.wand) != nil)
    }
}
