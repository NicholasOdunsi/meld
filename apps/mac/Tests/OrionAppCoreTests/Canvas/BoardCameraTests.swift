import CoreGraphics
import Testing
@testable import OrionAppCore

struct BoardCameraTests {
    @Test func convertsBothWays() {
        let camera = BoardCamera(scrollX: 10, scrollY: -20, zoom: 2)
        let view = camera.toView(CGPoint(x: 5, y: 30))
        #expect(view == CGPoint(x: 30, y: 20))
        #expect(camera.toScene(view) == CGPoint(x: 5, y: 30))
        #expect(camera.toView(CGRect(x: 0, y: 0, width: 10, height: 5)) == CGRect(x: 20, y: -40, width: 20, height: 10))
    }

    @Test func clampsZoom() {
        #expect(BoardCamera(zoom: 0.0001).zoom == 0.01)
        #expect(BoardCamera(zoom: 99).zoom == 30)
        #expect(BoardCamera(zoom: .nan).zoom == 1)
    }

    @Test func panMovesContentWithTheFingers() {
        var camera = BoardCamera(zoom: 2)
        camera.pan(by: CGSize(width: 20, height: -10))
        #expect(camera.toView(.zero) == CGPoint(x: 20, y: -10))
    }

    @Test func zoomKeepsTheAnchorStill() {
        var camera = BoardCamera(scrollX: 3, scrollY: 4, zoom: 1)
        let anchor = CGPoint(x: 200, y: 100)
        let before = camera.toScene(anchor)
        camera.setZoom(2.5, keeping: anchor)
        #expect(camera.zoom == 2.5)
        let after = camera.toScene(anchor)
        #expect(abs(after.x - before.x) < 1e-9 && abs(after.y - before.y) < 1e-9)
    }

    @Test func zoomLadderSteps() {
        #expect(BoardCamera.nextZoom(after: 1, zoomingIn: true) == 1.5)
        #expect(BoardCamera.nextZoom(after: 1, zoomingIn: false) == 0.75)
        #expect(BoardCamera.nextZoom(after: 30, zoomingIn: true) == 30)
        #expect(BoardCamera.nextZoom(after: 0.01, zoomingIn: false) == 0.01)
        #expect(BoardCamera.nextZoom(after: 1.2, zoomingIn: true) == 1.5)
    }

    @Test func fitsContentCentred() {
        let camera = BoardCamera.fitting(CGRect(x: 100, y: 100, width: 400, height: 200), in: CGSize(width: 1000, height: 600))
        #expect(camera.zoom == 1)
        let centre = camera.toView(CGPoint(x: 300, y: 200))
        #expect(centre == CGPoint(x: 500, y: 300))
        let small = BoardCamera.fitting(CGRect(x: 0, y: 0, width: 4000, height: 1000), in: CGSize(width: 1000, height: 600), padding: 50)
        #expect(small.zoom == 0.225)
    }

    @Test func visibleRect() {
        let camera = BoardCamera(scrollX: -100, scrollY: -50, zoom: 2)
        #expect(camera.visibleSceneRect(viewSize: CGSize(width: 800, height: 400)) == CGRect(x: 100, y: 50, width: 400, height: 200))
    }
}
