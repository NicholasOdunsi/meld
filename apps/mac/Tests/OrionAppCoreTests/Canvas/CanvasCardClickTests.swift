import Testing
@testable import OrionAppCore

struct CanvasCardClickTests {
    @Test func aDoubleClickPlaysAndEditTweaks() {
        #expect(CanvasCardClick.route(doubleClick: true, editButton: false) == .play)
        #expect(CanvasCardClick.route(doubleClick: false, editButton: true) == .tweak)
        // Edit wins if both are reported, so the pencil never plays the screen.
        #expect(CanvasCardClick.route(doubleClick: true, editButton: true) == .tweak)
        #expect(CanvasCardClick.route(doubleClick: false, editButton: false) == nil)
    }

    @Test func aDoubleClickOnAPageThatIsNotPlayingFallsThroughToTheCanvas() {
        #expect(CanvasCardClick.pageReceives(playing: false, mouseDownClickCount: 2) == false)
        #expect(CanvasCardClick.pageReceives(playing: false, mouseDownClickCount: 1))
        #expect(CanvasCardClick.pageReceives(playing: true, mouseDownClickCount: 2))
        // Moves and hovers are not mouse-downs, so the page keeps them.
        #expect(CanvasCardClick.pageReceives(playing: false, mouseDownClickCount: nil))
    }
}
