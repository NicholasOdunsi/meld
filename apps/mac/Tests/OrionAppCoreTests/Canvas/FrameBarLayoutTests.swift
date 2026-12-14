import CoreGraphics
import Foundation
import Testing
@testable import OrionAppCore

struct FrameBarLayoutTests {
    private let room = CGFloat.infinity

    @Test func aWideRestingCardShowsOnlyItsName() {
        let bar = FrameBarLayout.decide(screenWidth: 390, zoom: 1, hovered: false, selected: false, clearance: room)
        #expect(bar.hidden == false)
        #expect(bar.density == .full)
        #expect(bar.showsControls == false)
    }

    @Test func hoverOrSelectionBringsTheControlsBack() {
        let hovered = FrameBarLayout.decide(screenWidth: 390, zoom: 1, hovered: true, selected: false, clearance: room)
        let selected = FrameBarLayout.decide(screenWidth: 400, zoom: 1, hovered: false, selected: true, clearance: room)
        #expect(hovered.showsControls)
        #expect(hovered.density == .full)
        #expect(selected.showsControls)
        #expect(selected.density == .full)
    }

    @Test func aSelectedMediumCardKeepsIconControlsAndAnUnselectedOneDoesNot() {
        let selected = FrameBarLayout.decide(screenWidth: 200, zoom: 1, hovered: false, selected: true, clearance: room)
        let hovered = FrameBarLayout.decide(screenWidth: 200, zoom: 1, hovered: true, selected: false, clearance: room)
        let resting = FrameBarLayout.decide(screenWidth: 200, zoom: 0.5, hovered: false, selected: false, clearance: room)
        #expect(selected.density == .nameWithControls)
        #expect(selected.showsControls)
        #expect(hovered.density == .compact)
        #expect(hovered.showsControls == false)
        #expect(resting.density == .compact)
        #expect(resting.showsControls == false)
    }

    @Test func aNarrowCardDropsToTheNameEvenWhenHeld() {
        let bar = FrameBarLayout.decide(screenWidth: 100, zoom: 1, hovered: true, selected: true, clearance: room)
        #expect(bar.hidden == false)
        #expect(bar.density == .compact)
        #expect(bar.showsControls == false)
        let edge = FrameBarLayout.decide(screenWidth: 160, zoom: 1, hovered: false, selected: true, clearance: room)
        #expect(edge.density == .nameWithControls)
        #expect(edge.showsControls)
    }

    @Test func theBarHidesWhenTheFrameIsTinyUnlessItIsSelected() {
        let zoomedOut = FrameBarLayout.decide(screenWidth: 400, zoom: 0.17, hovered: true, selected: false, clearance: room)
        let narrow = FrameBarLayout.decide(screenWidth: 63, zoom: 1, hovered: false, selected: false, clearance: room)
        let held = FrameBarLayout.decide(screenWidth: 40, zoom: 0.1, hovered: false, selected: true, clearance: room)
        let justBigEnough = FrameBarLayout.decide(screenWidth: 64, zoom: 0.18, hovered: false, selected: false, clearance: room)
        #expect(zoomedOut.hidden)
        #expect(narrow.hidden)
        #expect(held.hidden == false)
        #expect(held.density == .compact)
        #expect(held.showsControls == false)
        #expect(justBigEnough.hidden == false)
    }

    @Test func theBarHidesWhenItWouldCoverTheFrameAboveIt() {
        let blocked = FrameBarLayout.decide(screenWidth: 390, zoom: 1, hovered: true, selected: true, clearance: 31)
        let clear = FrameBarLayout.decide(screenWidth: 390, zoom: 1, hovered: false, selected: false, clearance: 32)
        #expect(blocked.hidden)
        #expect(clear.hidden == false)
    }

    @Test func clearanceIsTheGapToTheFrameAboveInTheSameColumn() {
        let box = CGRect(x: 100, y: 200, width: 390, height: 400)
        let above = CGRect(x: 80, y: 0, width: 200, height: 190)
        let beside = CGRect(x: 600, y: 0, width: 200, height: 180)
        let overlapping = CGRect(x: 100, y: 150, width: 100, height: 80)
        #expect(FrameBarLayout.clearanceAbove(box, among: [above, beside, overlapping]) == 10)
        #expect(FrameBarLayout.clearanceAbove(box, among: [beside]) == .infinity)
        #expect(FrameBarLayout.clearanceAbove(box, among: []) == .infinity)
    }
}
