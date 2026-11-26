import Foundation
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

    @Test func droppingAGitHubLinkOpensBrowserAndAsks() {
        let model = WorkspaceModel()
        model.receive(DropClassifier.classify(text: "https://github.com/acme/starlight"))
        #expect(model.panes.tools == [.browser])
        #expect(model.browserURL?.absoluteString == "https://github.com/acme/starlight")
        #expect(model.waly == WalyMessage(text: "What do you want me to do with acme/starlight?", style: .bubble))
    }

    @Test func textDropReusesDocsAndClearsFilePreview() {
        let model = WorkspaceModel()
        model.receive(.file(URL(fileURLWithPath: "/tmp/brief.pdf")))
        model.receive(.text("A new brief"))
        #expect(model.panes.tools == [.docs])
        #expect(model.droppedText == "A new brief")
        #expect(model.droppedFile == nil)
        model.close(.docs)
        #expect(model.droppedText == nil)
    }

    @Test func artExistsForEveryTool() {
        for tool in WorkspaceTool.allCases { #expect(WorkspaceArt.image(WorkspaceArt.tool(tool)) != nil) }
        #expect(WorkspaceArt.image(.wand) != nil)
        #expect(WorkspaceArt.image(.docsSelected) != nil)
    }
}
