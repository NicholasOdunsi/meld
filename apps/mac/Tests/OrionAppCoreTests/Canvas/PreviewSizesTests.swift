import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct PreviewSizesTests {
    @Test func widthsArePhoneTabletAndDesktop() {
        #expect(PreviewSizes.widths.map(\.name) == ["Phone", "Tablet", "Desktop"])
        #expect(PreviewSizes.widths.map(\.size) == [
            CGSize(width: 390, height: 844),
            CGSize(width: 834, height: 1112),
            CGSize(width: 1440, height: 900),
        ])
    }

    @Test func taskIDIsTheStarSuffix() {
        #expect(PreviewSizes.taskID(of: "star-section-Checkout") == "Checkout")
        #expect(PreviewSizes.taskID(of: "STAR-SECTION-Checkout") == "Checkout")
        #expect(PreviewSizes.taskID(of: "star-section-") == nil)
        #expect(PreviewSizes.taskID(of: "star-section") == nil)
        #expect(PreviewSizes.taskID(of: "frame-1") == nil)
        #expect(PreviewSizes.taskID(of: "") == nil)
    }

    @Test func laysTheThreeFramesBesideTheStar() {
        let star = area("star-section-checkout", CGRect(x: 120, y: 80, width: 960, height: 640))
        let frames = PreviewSizes.frames(for: star, ids: BoardIDs.counting(now: 5_000))
        #expect(frames.count == 3)
        guard frames.count == 3 else { return }

        #expect(frames.map(\.name) == ["Phone", "Tablet", "Desktop"])
        #expect(frames.allSatisfy { $0.kind == .frame && !$0.isDeleted })
        #expect(Set(frames.map(\.id)).count == 3)
        #expect(!frames.map(\.id).contains(star.id))

        // 80 pt to the right of the Star, then 80 pt between frames, tops aligned with the Star.
        #expect(frames[0].x == 1_160)
        #expect(frames[0].y == 80)
        #expect(frames[0].width == 390)
        #expect(frames[0].height == 844)
        #expect(frames[1].x == 1_630)
        #expect(frames[1].y == 80)
        #expect(frames[1].width == 834)
        #expect(frames[1].height == 1_112)
        #expect(frames[2].x == 2_544)
        #expect(frames[2].y == 80)
        #expect(frames[2].width == 1_440)
        #expect(frames[2].height == 900)

        #expect(frames[0].customData == ["orionPreviewOf": .string("checkout"), "orionPreviewWidth": .int(390)])
        #expect(frames[1].customData == ["orionPreviewOf": .string("checkout"), "orionPreviewWidth": .int(834)])
        #expect(frames[2].customData == ["orionPreviewOf": .string("checkout"), "orionPreviewWidth": .int(1440)])
    }

    @Test func framesNeedAStarArea() {
        let box = area("frame-1", CGRect(x: 0, y: 0, width: 200, height: 100))
        #expect(PreviewSizes.frames(for: box, ids: BoardIDs.counting(now: 1)).isEmpty)
        let blank = area("star-section-", CGRect(x: 0, y: 0, width: 200, height: 100))
        #expect(PreviewSizes.frames(for: blank, ids: BoardIDs.counting(now: 1)).isEmpty)
    }

    @Test func existingFindsThatTasksFramesOnly() {
        let checkout = area("star-section-checkout", CGRect(x: 120, y: 80, width: 960, height: 640))
        let check = area("star-section-check", CGRect(x: 0, y: 400, width: 200, height: 100))
        let checkoutFrames = PreviewSizes.frames(for: checkout, ids: BoardIDs.counting(now: 2))
        let checkFrames = PreviewSizes.frames(for: check, ids: BoardIDs.counting(now: 8))
        #expect(checkoutFrames.count == 3)
        #expect(checkFrames.count == 3)
        guard checkoutFrames.count == 3, checkFrames.count == 3 else { return }

        var deletedPhone = checkoutFrames[0]
        deletedPhone.isDeleted = true
        var renamedDesktop = checkoutFrames[2]
        renamedDesktop.name = "Handset"
        let shape = BoardElement(
            id: "shape",
            type: "rectangle",
            fields: [
                "x": .int(0), "y": .int(0), "width": .int(390), "height": .int(844),
                "customData": .object([
                    "orionPreviewOf": .string("checkout"),
                    "orionPreviewWidth": .int(390),
                ]),
            ]
        )
        let oddWidth = BoardFactory.frame(
            rect: CGRect(x: 0, y: 0, width: 100, height: 100), name: "Phone", ids: BoardIDs.counting(now: 20)
        )
        var odd = oddWidth
        odd.customData = ["orionPreviewOf": .string("checkout"), "orionPreviewWidth": .int(100)]

        let elements = [checkout, shape, deletedPhone, checkoutFrames[1], renamedDesktop, odd] + checkFrames
        let found = PreviewSizes.existing(for: "checkout", in: elements)
        #expect(found.map(\.id) == [checkoutFrames[1].id, renamedDesktop.id])
        #expect(PreviewSizes.existing(for: "check", in: elements).map(\.id) == checkFrames.map(\.id))
        #expect(PreviewSizes.existing(for: "missing", in: elements).isEmpty)

        let everyone = [checkout, shape] + checkoutFrames + checkFrames
        #expect(PreviewSizes.existing(for: "checkout", in: everyone).map(\.id) == checkoutFrames.map(\.id))
        #expect(PreviewSizes.existing(for: "Checkout", in: everyone).isEmpty)
    }

    @Test func addingThenRemovingTheFramesRestoresTheBoard() {
        let star = area("star-section-checkout", CGRect(x: 120, y: 80, width: 960, height: 640))
        let other = area("star-section-other", CGRect(x: 4_000, y: 0, width: 100, height: 80))
        var elements = [star, other]
        let original = elements
        elements.append(contentsOf: PreviewSizes.frames(for: star, ids: BoardIDs.counting(now: 3)))
        let added = PreviewSizes.existing(for: "checkout", in: elements)
        #expect(added.count == 3)
        guard added.count == 3 else { return }
        let ids = Set(added.map(\.id))
        elements.removeAll { ids.contains($0.id) }
        #expect(elements == original)
    }

    private func area(_ id: String, _ rect: CGRect) -> BoardElement {
        BoardFactory.frame(rect: rect, name: "Star", ids: BoardIDs.counting(now: 1)).copy(id: id)
    }
}
