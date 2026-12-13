// apps/mac/Tests/OrionAppCoreTests/Canvas/SiteFlowPlacementTests.swift
import CoreGraphics
import Testing
@testable import OrionAppCore

struct SiteFlowPlacementTests {
    private let star = "11111111-1111-4111-8111-111111111111"
    private let shopping = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let account = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    private let ids = BoardIDs.counting(now: 1)

    private func section() -> BoardElement {
        BoardFactory.frame(rect: CGRect(x: 100, y: 50, width: 960, height: 640), name: "Shop", ids: ids)
            .copy(id: "star-section-" + star)
    }

    private func box(_ x: Double, _ y: Double, id: String) -> BoardElement {
        BoardFactory.shape(.rectangle, rect: CGRect(x: x, y: y, width: 100, height: 100), style: BoardStyle(), ids: ids)
            .copy(id: id)
    }

    private func card(_ flowID: String, in elements: [BoardElement]) -> BoardElement? {
        elements.first { !$0.isDeleted && BoardFactory.flowID(fromLink: $0.link) == flowID }
    }

    @Test func replacesTheStarAreaInPlaceAndShiftsWhatIsRightOfIt() throws {
        let child = { () -> BoardElement in
            var element = box(200, 100, id: "child")
            element.frameID = "star-section-" + star
            return element
        }()
        let elements = [section(), child, box(1200, 100, id: "right"), box(1200, 2000, id: "below"), box(-500, 100, id: "left")]
        let next = try #require(SiteFlowPlacement.place(starID: star.uppercased(), flowIDs: [shopping, account],
                                                        elements: elements, ids: ids))
        #expect(next.first { $0.id == "star-section-" + star }?.isDeleted == true)
        #expect(next.first { $0.id == "child" }?.frameID == nil)
        let first = try #require(card(shopping, in: next))
        let second = try #require(card(account, in: next))
        #expect(BoardGeometry.box(of: first) == CGRect(x: 100, y: 50, width: 1280, height: 800))
        #expect(BoardGeometry.box(of: second) == CGRect(x: 1460, y: 50, width: 1280, height: 800))
        // The cards end at 2740; the area ended at 1060, so things to its right move 1680.
        #expect(next.first { $0.id == "right" }?.x == 2880)
        #expect(next.first { $0.id == "below" }?.x == 1200)
        #expect(next.first { $0.id == "left" }?.x == -500)
        #expect(SiteFlowPlacement.place(starID: star, flowIDs: [shopping, account], elements: next, ids: ids) == nil)
    }

    @Test func aNewFlowGoesRightOfTheStarsOtherCards() throws {
        let first = try #require(SiteFlowPlacement.place(starID: star, flowIDs: [shopping], elements: [section()], ids: ids))
        let next = try #require(SiteFlowPlacement.place(starID: star, flowIDs: [shopping, account], elements: first, ids: ids))
        let added = try #require(card(account, in: next))
        #expect(BoardGeometry.box(of: added) == CGRect(x: 1460, y: 50, width: 1280, height: 800))
        #expect(SiteFlowPlacement.cards(flowIDs: [shopping, account], elements: next).count == 2)
    }

    @Test func withNoStarAreaCardsGoRightOfEverything() throws {
        let next = try #require(SiteFlowPlacement.place(starID: star, flowIDs: [shopping],
                                                        elements: [box(0, 0, id: "a")], ids: ids))
        let added = try #require(card(shopping, in: next))
        #expect(BoardGeometry.box(of: added).minX == 180)
        #expect(BoardGeometry.box(of: added).minY == 0)
    }
}
