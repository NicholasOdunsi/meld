import Testing
@testable import Orion

struct LayersTabTests {
    @Test func theTopThirdOfARowLandsBefore() {
        let zone = LayerDrop.zone(y: 5, height: 30, allowsChildren: true)
        #expect(zone == .before)
        #expect(zone.position == "before")
        #expect(LayerDrop.zone(y: 0, height: 30, allowsChildren: true) == .before)
    }

    @Test func theMiddleOfARowLandsInsideWhenItCanHaveChildren() {
        let zone = LayerDrop.zone(y: 15, height: 30, allowsChildren: true)
        #expect(zone == .inside)
        #expect(zone.position == "inside-end")
        #expect(LayerDrop.zone(y: 12, height: 30, allowsChildren: true) == .inside)
    }

    @Test func theBottomThirdOfARowLandsAfter() {
        let zone = LayerDrop.zone(y: 25, height: 30, allowsChildren: true)
        #expect(zone == .after)
        #expect(zone.position == "after")
        #expect(LayerDrop.zone(y: 30, height: 30, allowsChildren: true) == .after)
    }

    @Test func aRowThatCannotHaveChildrenSplitsInHalf() {
        #expect(LayerDrop.zone(y: 14, height: 30, allowsChildren: false) == .before)
        #expect(LayerDrop.zone(y: 15, height: 30, allowsChildren: false) == .after)
        #expect(LayerDrop.allowsChildren(tag: "img") == false)
        #expect(LayerDrop.allowsChildren(tag: "IMG") == false)
        #expect(LayerDrop.allowsChildren(tag: "div") == true)
        #expect(LayerDrop.allowsChildren(tag: "button") == true)
    }
}
