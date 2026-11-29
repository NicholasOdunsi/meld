import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct WorkspaceRulesTests {
    // MARK: tools and shortcuts
    @Test func lettersMapToTools() {
        #expect(WorkspaceTool(key: "d") == .docs)
        #expect(WorkspaceTool(key: "C") == .canvas)
        #expect(WorkspaceTool(key: "o") == .browser)
        #expect(WorkspaceTool(key: "t") == nil)
        #expect(WorkspaceTool(key: "x") == nil)
    }

    @Test func shortcutOnlyWhenNothingFocusedAndNoCommandOrControl() {
        #expect(WorkspacePanes.shortcut(key: "d", commandOrControl: false, focusedPane: nil) == .docs)
        #expect(WorkspacePanes.shortcut(key: "d", commandOrControl: false, focusedPane: .docs) == nil)
        #expect(WorkspacePanes.shortcut(key: "c", commandOrControl: false, focusedPane: .canvas) == nil)
        #expect(WorkspacePanes.shortcut(key: "c", commandOrControl: true, focusedPane: nil) == nil)
    }

    @Test func requestOpensFlashesAndIgnoresTerminal() {
        var panes = WorkspacePanes()
        #expect(panes.request(.docs) == .open(.docs))
        #expect(panes.request(.docs) == .flash(.docs))
        #expect(panes.request(.canvas) == .open(.canvas))
        #expect(panes.request(.browser) == .open(.browser))
        #expect(panes.request(.terminal) == .ignore)
        #expect(panes.tools == [.docs, .canvas, .browser])
        #expect(panes.request(.browser) == .flash(.browser))
        panes.close(.canvas)
        #expect(panes.tools == [.docs, .browser])
        #expect(panes.request(.canvas) == .open(.canvas))
        #expect(panes.tools.last == .canvas)
        #expect(WorkspacePanes(tools: [.terminal, .docs]).tools == [.docs])
    }

    // MARK: layout
    @Test func layoutsForOneToFour() {
        let size = CGSize(width: 1000, height: 600)
        #expect(PaneLayout.frames(count: 0, in: size, gap: 10).isEmpty)
        #expect(PaneLayout.frames(count: 1, in: size, gap: 10) == [CGRect(x: 0, y: 0, width: 1000, height: 600)])
        #expect(PaneLayout.frames(count: 2, in: size, gap: 10) == [
            CGRect(x: 0, y: 0, width: 495, height: 600), CGRect(x: 505, y: 0, width: 495, height: 600)])
        #expect(PaneLayout.frames(count: 3, in: size, gap: 10) == [
            CGRect(x: 0, y: 0, width: 495, height: 600),
            CGRect(x: 505, y: 0, width: 495, height: 295), CGRect(x: 505, y: 305, width: 495, height: 295)])
        #expect(PaneLayout.frames(count: 4, in: size, gap: 10) == [
            CGRect(x: 0, y: 0, width: 495, height: 295), CGRect(x: 505, y: 0, width: 495, height: 295),
            CGRect(x: 0, y: 305, width: 495, height: 295), CGRect(x: 505, y: 305, width: 495, height: 295)])
        #expect(PaneLayout.frames(count: 5, in: size, gap: 10).count == 4)
    }

    // MARK: drops
    @Test func classifiesGitHubRepoLinks() {
        let item = DropClassifier.classify(text: "  https://github.com/acme/starlight/tree/main  ")
        #expect(item == .githubRepo(owner: "acme", repo: "starlight",
                                    url: URL(string: "https://github.com/acme/starlight/tree/main")!))
        #expect(item.tool == .browser)
        #expect(item.displayName == "acme/starlight")
    }

    @Test func gitHubWithoutRepoIsAPlainLink() {
        #expect(DropClassifier.classify(text: "https://github.com/acme") == .webLink(URL(string: "https://github.com/acme")!))
    }

    @Test func classifiesWebLinksTextAndFiles() {
        #expect(DropClassifier.classify(text: "orion.dev/pricing") == .webLink(URL(string: "https://orion.dev/pricing")!))
        #expect(DropClassifier.classify(text: "make a landing page") == .text("make a landing page"))
        let file = URL(fileURLWithPath: "/tmp/brief.pdf")
        #expect(DropClassifier.classify(fileURL: file) == .file(file))
        #expect(DroppedItem.file(file).tool == .docs)
        #expect(DroppedItem.file(file).displayName == "brief.pdf")
        #expect(DroppedItem.text("hi").tool == .docs)
    }
}
