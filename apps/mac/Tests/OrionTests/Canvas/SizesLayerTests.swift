import CoreGraphics
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct SizesLayerTests {
    @Test func sizesToggleExplainsWhyItIsDisabled() {
        #expect(sizesToggleHelp(previewRunning: false) == "Start the preview first")
        #expect(sizesToggleHelp(previewRunning: true) == "Sizes")
    }

    @Test func sizePreviewsUseTheFramesTrueSizeScaledByZoom() throws {
        let star = area("star-section-checkout", CGRect(x: 120, y: 80, width: 960, height: 640))
        let frames = PreviewSizes.frames(for: star, ids: BoardIDs.counting(now: 4))
        let url = try #require(URL(string: "http://127.0.0.1:9/"))
        let camera = BoardCamera(scrollX: 10, scrollY: -5, zoom: 2)
        let placements = sizePreviewPlacements(
            elements: [star] + frames, camera: camera, urls: ["checkout": url]
        )
        #expect(placements.map(\.name) == ["Phone", "Tablet", "Desktop"])
        guard placements.count == 3 else { return }
        for placement in placements {
            let element = try #require(frames.first { $0.id == placement.elementID })
            #expect(placement.taskID == "checkout")
            #expect(placement.url == url)
            #expect(placement.view == camera.toView(BoardGeometry.box(of: element)))
            #expect(sizePreviewLayoutSize(placement.view, zoom: camera.zoom) == CGSize(
                width: CGFloat(element.width), height: CGFloat(element.height)
            ))
        }
        #expect(sizePreviewPlacements(elements: [star] + frames, camera: camera, urls: [:]).isEmpty)
        #expect(sizePreviewPlacements(elements: [star] + frames, camera: camera, urls: ["other": url]).isEmpty)

        let phone = placements[0]
        #expect(phone.view.width == 780)
        #expect(phone.view.height == 1_688)
        #expect(phone.view.origin.x == 2_340)
        #expect(phone.view.origin.y == 150)
    }

    @Test func turningSizesOnFitsTheCameraInOneUndoStep() async throws {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let star = area("star-section-checkout", CGRect(x: 120, y: 80, width: 960, height: 640))
        let far = BoardElement(
            id: "far", type: "rectangle",
            fields: ["x": .int(20_000), "y": .int(0), "width": .int(10), "height": .int(10)]
        )
        let store = await open([star, far], source: source)
        let original = store.elements
        togglePreviewSizes(of: star, in: store)

        let placed = PreviewSizes.existing(for: "checkout", in: store.elements)
        #expect(placed.map(\.name) == ["Phone", "Tablet", "Desktop"])
        #expect(placed.map(\.x) == [1_160, 1_630, 2_544])
        #expect(store.elements.count == original.count + 3)
        #expect(store.history.canUndo)
        let bounds = try #require(BoardGeometry.bounds(of: [star] + placed))
        #expect(store.camera == BoardCamera.fitting(bounds, in: store.viewSize, maxZoom: 1))
        #expect(store.camera.zoom == 1)

        store.undo()
        #expect(store.elements == original)
        #expect(!store.history.canUndo)
    }

    @Test func togglingTwiceLeavesTheBoardUnchanged() async throws {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let star = area("star-section-checkout", CGRect(x: 120, y: 80, width: 960, height: 640))
        let store = await open([star], source: source)
        let original = store.elements

        togglePreviewSizes(of: star, in: store)
        try #require(PreviewSizes.existing(for: "checkout", in: store.elements).count == 3)
        let fitted = store.camera
        togglePreviewSizes(of: star, in: store)

        #expect(store.elements == original)
        #expect(PreviewSizes.existing(for: "checkout", in: store.elements).isEmpty)
        #expect(store.camera == fitted)

        togglePreviewSizes(of: star, in: store)
        #expect(PreviewSizes.existing(for: "checkout", in: store.elements).map(\.name) == ["Phone", "Tablet", "Desktop"])
    }

    @Test func turningSizesOffRemovesOnlyThatTasksFrames() async throws {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let checkout = area("star-section-checkout", CGRect(x: 120, y: 80, width: 960, height: 640))
        let other = area("star-section-other", CGRect(x: 4_000, y: 10, width: 200, height: 120))
        let ids = BoardIDs.counting(now: 3)
        let checkoutFrames = PreviewSizes.frames(for: checkout, ids: ids)
        let otherFrames = PreviewSizes.frames(for: other, ids: ids)
        let store = await open([checkout, other] + checkoutFrames + otherFrames, source: source)

        togglePreviewSizes(of: checkout, in: store)
        #expect(PreviewSizes.existing(for: "checkout", in: store.elements).isEmpty)
        #expect(PreviewSizes.existing(for: "other", in: store.elements).map(\.id) == otherFrames.map(\.id))
        #expect(store.elements.contains { $0.id == checkout.id })
        #expect(store.history.canUndo)
        store.undo()
        #expect(PreviewSizes.existing(for: "checkout", in: store.elements).map(\.id) == checkoutFrames.map(\.id))
    }

    @Test func aFrameThatIsNotAStarDoesNotGainSizes() async {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let box = BoardFactory.frame(
            rect: CGRect(x: 0, y: 0, width: 100, height: 80), name: "Box", ids: BoardIDs.counting(now: 1)
        )
        let store = await open([box], source: source)
        togglePreviewSizes(of: box, in: store)
        #expect(store.elements == [box])
        #expect(!store.history.canUndo)
    }

    /// The store holds its source weakly, so `source` has to stay alive for the whole test.
    private func open(_ elements: [BoardElement], source: FakeBoardSource) async -> BoardStore {
        source.readResult = .ok(revision: 1, document: BoardDocument(elements: elements))
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 100 })
        await store.open()
        store.viewSize = CGSize(width: 20_000, height: 20_000)
        return store
    }

    private func area(_ id: String, _ rect: CGRect) -> BoardElement {
        BoardFactory.frame(rect: rect, name: "Star", ids: BoardIDs.counting(now: 1)).copy(id: id)
    }
}
