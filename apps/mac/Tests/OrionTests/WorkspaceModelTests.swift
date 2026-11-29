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
        model.request(.canvas); model.request(.browser)
        #expect(model.panes.tools == [.docs, .canvas, .browser])
        model.close(.docs)
        model.request(.docs)
        #expect(model.panes.tools == [.canvas, .browser, .docs])
    }

    @Test func closingTheFocusedPaneClearsFocus() {
        let model = WorkspaceModel()
        model.request(.docs)
        model.focused = .docs
        model.close(.docs)
        #expect(model.focused == nil)
    }

    @Test func droppingAGitHubLinkStagesItWithoutOpeningBrowser() {
        let model = WorkspaceModel()
        model.receive(DropClassifier.classify(text: "https://github.com/acme/starlight"))
        #expect(model.panes.tools.isEmpty)
        #expect(model.browserURL == nil)
        #expect(model.stagedLink?.absoluteString == "https://github.com/acme/starlight")
        #expect(model.developmentSetup == .ready)
        #expect(model.viewStagedLink())
        #expect(model.panes.tools == [.browser])
        #expect(model.browserURL?.absoluteString == "https://github.com/acme/starlight")
    }

    @Test func pastingAWebLinkLeavesTheCurrentBrowserPageAlone() throws {
        let model = WorkspaceModel()
        let original = try #require(URL(string: "https://example.com/current"))
        model.browse(original)
        model.request(.browser)
        model.receive(DropClassifier.classify(text: "https://example.com/new"))
        #expect(model.browserURL == original)
        #expect(model.stagedLink?.absoluteString == "https://example.com/new")
        #expect(model.viewStagedLink())
        #expect(model.browserURL?.absoluteString == "https://example.com/new")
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
    }
}
