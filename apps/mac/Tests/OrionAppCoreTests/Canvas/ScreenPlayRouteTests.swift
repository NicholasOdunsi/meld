import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct ScreenPlayRouteTests {
    private func screen(_ id: String, key: String?, state: StreamScreen.State = .built) -> StreamScreen {
        StreamScreen(id: id, name: id, state: state, versionID: "v", formFactor: "mobile",
                     createdAt: .distantPast, updating: false, screenKey: key)
    }

    private func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.001 }

    @Test func actionKeysComeFromMeldActions() {
        let html = """
        <button data-meld-action="signup">Go</button>
        <a data-meld-action = 'dashboard'>Dash</a>
        <button data-meld-action="Nope">Bad</button>
        <button data-meld-action="">Empty</button>
        <span data-meld-action=done>Done</span>
        """
        #expect(ScreenPlayRoute.actionKeys(in: html) == ["signup", "dashboard", "done"])
        #expect(ScreenPlayRoute.actionKeys(in: "<p>Hi</p>").isEmpty)
    }

    @Test func aKeyResolvesToABuiltScreen() {
        let screens = [screen("A1", key: "welcome"), screen("B2", key: "signup"), screen("C3", key: "later", state: .building)]
        #expect(ScreenPlayRoute.target(forKey: "signup", among: screens)?.id == "B2")
        #expect(ScreenPlayRoute.target(forKey: "later", among: screens) == nil)
        #expect(ScreenPlayRoute.target(forKey: "nope", among: screens) == nil)
        #expect(ScreenPlayRoute.boardScreenID(for: screens[1]) == "ds-b2")
    }

    @Test func goingForwardAndBack() {
        var route = ScreenPlayRoute(home: "ds-a")
        #expect(!route.canGoBack)
        #expect(route.current == "ds-a")
        route.go(to: "ds-b")
        route.go(to: "ds-c")
        #expect(route.current == "ds-c")
        #expect(route.backStack == ["ds-a", "ds-b"])
        #expect(route.goBack() == "ds-b")
        #expect(route.goBack() == "ds-a")
        #expect(route.goBack() == nil)
        #expect(route.current == "ds-a")
        #expect(!route.canGoBack)
    }

    @Test func goingToTheScreenAlreadyShownAddsNothing() {
        var route = ScreenPlayRoute(home: "ds-a")
        route.go(to: "ds-a")
        #expect(!route.canGoBack)
    }

    @Test func theBackStackKeepsTheLatestFifty() {
        var route = ScreenPlayRoute(home: "ds-0")
        for index in 1...60 { route.go(to: "ds-\(index)") }
        #expect(route.backStack.count == ScreenPlayRoute.maxBack)
        #expect(route.backStack.first == "ds-10")
        #expect(route.backStack.last == "ds-59")
        #expect(route.current == "ds-60")
    }

    @Test func thePageKeepsItsOwnSizeOnlyWhenTheShapeDiffers() {
        #expect(ScreenPlayRoute.pageSize(content: CGSize(width: 390, height: 844), box: CGSize(width: 390, height: 844)) == nil)
        #expect(ScreenPlayRoute.pageSize(content: CGSize(width: 390, height: 844), box: CGSize(width: 780, height: 1688)) == nil)
        #expect(ScreenPlayRoute.pageSize(content: CGSize(width: 1280, height: 832), box: CGSize(width: 390, height: 844))
                == CGSize(width: 1280, height: 832))
        #expect(ScreenPlayRoute.pageSize(content: .zero, box: CGSize(width: 390, height: 844)) == nil)
    }

    @Test func letterboxFitsInsideAndCentres() {
        let rect = ScreenPlayRoute.letterbox(CGSize(width: 1280, height: 832), in: CGRect(x: 0, y: 0, width: 390, height: 844))
        #expect(close(rect.width, 390))
        #expect(close(rect.height, 253.5))
        #expect(close(rect.midY, 422))
        #expect(close(rect.minX, 0))
    }
}
