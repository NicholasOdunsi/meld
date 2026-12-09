import CoreGraphics
import Foundation
import OrionAppCore
import Testing
@testable import Orion

struct StarPreviewLayerTests {
    @Test func cameraMathsPlacesTheInsetRect() {
        let taskID = "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE"
        let camera = BoardCamera(scrollX: 10, scrollY: -20, zoom: 2)
        let rects = starPreviewRects(
            elements: [star(taskID, rect: CGRect(x: 100, y: 200, width: 960, height: 640))],
            camera: camera,
            running: [taskID]
        )
        let rect = rects[taskID]
        // view = (scene + scroll) × zoom, then inset by 2 scene points (4 view points at zoom 2).
        #expect(rect?.origin.x == 224)
        #expect(rect?.origin.y == 364)
        #expect(rect?.width == 1912)
        #expect(rect?.height == 1272)
    }

    @Test func insetIsTwoScenePoints() {
        let taskID = "task-inset"
        let identity = starPreviewRects(
            elements: [star(taskID, rect: CGRect(origin: CGPoint.zero, size: CGSize(width: 960, height: 640)))],
            camera: BoardCamera(zoom: 1),
            running: [taskID]
        )[taskID]
        #expect(identity?.origin.x == 2)
        #expect(identity?.origin.y == 2)
        #expect(identity?.width == 956)
        #expect(identity?.height == 636)

        let zoomed = starPreviewRects(
            elements: [star(taskID, rect: CGRect(origin: CGPoint.zero, size: CGSize(width: 100, height: 100)))],
            camera: BoardCamera(zoom: 3),
            running: [taskID]
        )[taskID]
        // 2 scene points × zoom 3 = 6 view points on every edge.
        #expect(zoomed?.origin.x == 6)
        #expect(zoomed?.origin.y == 6)
        #expect(zoomed?.width == 288)
        #expect(zoomed?.height == 288)
    }

    @Test func tinyRectIsHidden() {
        let taskID = "task-tiny"
        let rect = starPreviewRects(
            elements: [star(taskID, rect: CGRect(origin: CGPoint.zero, size: CGSize(width: 100, height: 40)))],
            camera: BoardCamera(zoom: 0.5),
            running: [taskID]
        )[taskID]
        #expect(rect?.origin.x == 1)
        #expect(rect?.origin.y == 1)
        #expect(rect?.width == 48)
        #expect(rect?.height == 18)
        #expect(rect.map(starPreviewHidesPage) == true)

        let short = starPreviewRects(
            elements: [star(taskID, rect: CGRect(origin: CGPoint.zero, size: CGSize(width: 204, height: 54)))],
            camera: BoardCamera(zoom: 1),
            running: [taskID]
        )[taskID]
        #expect(short?.width == 200)
        #expect(short?.height == 50)
        #expect(short.map(starPreviewHidesPage) == true)

        let usable = starPreviewRects(
            elements: [star(taskID, rect: CGRect(origin: CGPoint.zero, size: CGSize(width: 124, height: 84)))],
            camera: BoardCamera(zoom: 1),
            running: [taskID]
        )[taskID]
        #expect(usable?.width == 120)
        #expect(usable?.height == 80)
        #expect(usable.map(starPreviewHidesPage) == false)
    }

    @Test func onlyRunningStarsAreIncluded() {
        let runningID = "Running-Star"
        let idleID = "idle-star"
        let camera = BoardCamera()
        var deleted = star(runningID, rect: CGRect(origin: CGPoint.zero, size: CGSize(width: 200, height: 120)))
        deleted.isDeleted = true
        let shape = BoardElement(
            id: "star-section-shape",
            type: "rectangle",
            fields: ["x": .int(0), "y": .int(0), "width": .int(200), "height": .int(120)]
        )
        let rects = starPreviewRects(
            elements: [
                star(runningID, rect: CGRect(x: 10, y: 20, width: 200, height: 120)),
                star(idleID, rect: CGRect(x: 400, y: 20, width: 200, height: 120)),
                deleted,
                shape,
                star("other", rect: CGRect(x: 800, y: 20, width: 200, height: 120)),
            ],
            camera: camera,
            running: [runningID]
        )
        #expect(Set(rects.keys) == [runningID])
        #expect(rects[runningID]?.origin.x == 12)
        #expect(rects[runningID]?.origin.y == 22)
        #expect(starPreviewRects(elements: [star(runningID, rect: CGRect(origin: CGPoint.zero, size: CGSize(width: 200, height: 120)))], camera: camera, running: []).isEmpty)
    }

    private func star(_ taskID: String, rect: CGRect) -> BoardElement {
        BoardFactory.frame(rect: rect, name: "Star", ids: BoardIDs.counting(now: 1))
            .copy(id: "star-section-" + taskID.lowercased())
    }
}
