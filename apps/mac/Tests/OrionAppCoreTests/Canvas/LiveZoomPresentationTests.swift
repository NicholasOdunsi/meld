import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct LiveZoomPresentationTests {
    @Test func theFirstZoomLeavesTheLivePageUp() {
        var presentation = LiveZoomPresentation()
        let changed = presentation.note(zoom: 0.4, at: 1)
        #expect(changed == false)
        #expect(presentation.mode == .live)
        #expect(presentation.zoom == 0.4)
    }

    @Test func aZoomChangeShowsAStillUntilItSettles() {
        var presentation = LiveZoomPresentation()
        presentation.note(zoom: 1, at: 0)
        let changed = presentation.note(zoom: 0.5, at: 10)
        #expect(changed)
        #expect(presentation.mode == .snapshot)
        presentation.settle(at: 10 + LiveZoomPresentation.settleDelay - 0.001)
        #expect(presentation.mode == .snapshot)
        presentation.settle(at: 10 + LiveZoomPresentation.settleDelay)
        #expect(presentation.mode == .live)
        #expect(presentation.zoom == 0.5)
    }

    @Test func anotherChangeRestartsTheWait() {
        var presentation = LiveZoomPresentation()
        presentation.note(zoom: 1, at: 0)
        presentation.note(zoom: 0.5, at: 10)
        presentation.note(zoom: 0.25, at: 10.1)
        presentation.settle(at: 10.1 + LiveZoomPresentation.settleDelay - 0.001)
        #expect(presentation.mode == .snapshot)
        presentation.settle(at: 10.1 + LiveZoomPresentation.settleDelay)
        #expect(presentation.mode == .live)
    }

    @Test func theSameZoomDoesNotCoverThePage() {
        var presentation = LiveZoomPresentation()
        presentation.note(zoom: 1, at: 0)
        let changed = presentation.note(zoom: 1, at: 5)
        #expect(changed == false)
        #expect(presentation.mode == .live)
        #expect(presentation.changedAt == nil)
    }

    @Test func layoutStaysAtTheCSSSizeAtEveryZoom() {
        let small = LiveZoomPresentation.layoutSize(visual: CGSize(width: 195, height: 422), zoom: 0.5)
        let large = LiveZoomPresentation.layoutSize(visual: CGSize(width: 780, height: 1688), zoom: 2)
        #expect(small == CGSize(width: 390, height: 844))
        #expect(large == CGSize(width: 390, height: 844))
        #expect(LiveZoomPresentation.layoutSize(visual: CGSize(width: 390, height: 844), zoom: 1)
                == CGSize(width: 390, height: 844))
    }
}
