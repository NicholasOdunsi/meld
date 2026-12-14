import Testing
@testable import OrionAppCore

struct CanvasCardClickTests {
    @Test func aDoubleClickOnAPageThatIsNotPlayingFallsThroughToTheCanvas() {
        #expect(CanvasCardClick.pageReceives(playing: false, mouseDownClickCount: 2) == false)
        #expect(CanvasCardClick.pageReceives(playing: false, mouseDownClickCount: 1))
        #expect(CanvasCardClick.pageReceives(playing: true, mouseDownClickCount: 2))
        // Moves and hovers are not mouse-downs, so the page keeps them.
        #expect(CanvasCardClick.pageReceives(playing: false, mouseDownClickCount: nil))
    }
}
