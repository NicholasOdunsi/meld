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

    /// The owner's "double header": in full screen the screen's usable area still reserves the
    /// hidden 30 pt menu bar, so the tab bar sat 30 pt down under an empty band.
    @Test func fullScreenIgnoresTheReservedMenuBarAreaUntilChromeSlidesIn() {
        let top: CGFloat = 900
        // Menu bar hidden: nothing covers the window, even though the usable area ends at 870.
        #expect(WorkspaceTopBarLayout.chromeCover(windowTop: top, usableTop: 870, isFullScreen: true, overlays: []) == 0)
        // An overlay parked above the screen (hidden) still covers nothing.
        let parked = CGRect(x: 0, y: 900, width: 1440, height: 52)
        #expect(WorkspaceTopBarLayout.chromeCover(windowTop: top, usableTop: 870, isFullScreen: true, overlays: [parked]) == 0)
        // Pointer at the top: the menu bar + title bar slide down and the tab bar follows.
        let revealed = CGRect(x: 0, y: 848, width: 1440, height: 52)
        #expect(WorkspaceTopBarLayout.chromeCover(windowTop: top, usableTop: 870, isFullScreen: true, overlays: [revealed]) == 52)
        // A window that isn't full screen keeps clear of the menu bar it overlaps.
        #expect(WorkspaceTopBarLayout.chromeCover(windowTop: top, usableTop: 870, isFullScreen: false, overlays: []) == 30)
    }

    @Test func topBarStaysBelowTheMenuBarAndAboveThePanes() {
        let bar: CGFloat = 32
        // A taller title bar already clears the strip, which shares that band.
        let windowed = WorkspaceTopBarLayout.make(safeAreaTop: 52, barHeight: bar, isFullScreen: false)
        #expect(windowed == WorkspaceTopBarLayout(barTop: 0, contentPadding: 0))
        #expect(windowed.contentTop(safeAreaTop: 52) >= windowed.barTop + bar)

        // A shorter title bar: the strip hangs past it, so the panes move down.
        let short = WorkspaceTopBarLayout.make(safeAreaTop: 28, barHeight: bar, isFullScreen: false)
        #expect(short == WorkspaceTopBarLayout(barTop: 0, contentPadding: 4))
        #expect(short.contentTop(safeAreaTop: 28) == bar)

        // Full screen, menu bar hidden: the strip takes its own row.
        let full = WorkspaceTopBarLayout.make(safeAreaTop: 0, barHeight: bar, isFullScreen: true)
        #expect(full == WorkspaceTopBarLayout(barTop: 0, contentPadding: bar))
        #expect(full.contentTop(safeAreaTop: 0) == full.barTop + bar)

        // Full screen, menu bar and traffic lights showing: the strip sits
        // under that chrome, and the panes start under the strip. SwiftUI may
        // already be inset by part of the chrome.
        let menu = WorkspaceTopBarLayout.make(safeAreaTop: 30, barHeight: bar, isFullScreen: true, fullscreenChrome: 62)
        #expect(menu.barTop == 62)
        #expect(menu.contentTop(safeAreaTop: 30) == 62 + bar)
        let uncovered = WorkspaceTopBarLayout.make(safeAreaTop: 0, barHeight: bar, isFullScreen: true, fullscreenChrome: 62)
        #expect(uncovered == WorkspaceTopBarLayout(barTop: 62, contentPadding: 62 + bar))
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
