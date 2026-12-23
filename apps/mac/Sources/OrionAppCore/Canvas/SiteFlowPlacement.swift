import CoreGraphics
import Foundation

/// Where a GitHub site's flow cards go: in the same place as its Star area, left to right
/// (spec 3b). The area is removed, and things to its right that overlap the cards' rows move
/// right by the width gained, like expanding a flow card.
public enum SiteFlowPlacement {
    /// Same size as a site page picture, so snapshots fill the card.
    public static let cardSize = CGSize(width: 1280, height: 800)
    public static let gap = 80.0

    /// Live flow cards for any of `flowIDs`.
    public static func cards(flowIDs: [String], elements: [BoardElement]) -> [BoardElement] {
        let wanted = Set(flowIDs.map { $0.lowercased() })
        return elements.filter { element in
            guard !element.isDeleted, element.kind == .embeddable,
                  let id = BoardFactory.flowID(fromLink: element.link) else { return false }
            return wanted.contains(id)
        }
    }

    /// The board with a card for every flow in `flowIDs`, or nil when they all have one.
    public static func place(starID: String, flowIDs: [String], elements: [BoardElement], ids: BoardIDs) -> [BoardElement]? {
        placement(starID: starID, flowIDs: flowIDs, elements: elements, ids: ids)?.elements
    }

    /// `place`, plus how it moved things out of the cards' way (nil: nothing needed to move).
    public static func placement(starID: String, flowIDs: [String], elements: [BoardElement],
                                 ids: BoardIDs) -> (elements: [BoardElement], push: BoardPush?)? {
        let existing = cards(flowIDs: flowIDs, elements: elements)
        let present = Set(existing.compactMap { BoardFactory.flowID(fromLink: $0.link) })
        var missing: [String] = []
        for id in flowIDs.map({ $0.lowercased() }) where !present.contains(id) && !missing.contains(id) {
            missing.append(id)
        }
        guard !missing.isEmpty else { return nil }

        var next = elements
        let sectionID = "star-section-" + starID.lowercased()
        let origin: CGPoint
        let oldRight: Double?
        var spanTop: Double
        var spanBottom: Double
        if let index = next.firstIndex(where: { $0.id.lowercased() == sectionID && $0.kind == .frame && !$0.isDeleted }) {
            let area = BoardGeometry.box(of: next[index])
            origin = area.origin
            oldRight = area.maxX
            spanTop = area.minY
            spanBottom = area.maxY
            next[index].isDeleted = true
            // Drawings inside the area stay where they are, no longer clipped by a deleted frame.
            for child in next.indices where next[child].frameID?.lowercased() == sectionID {
                next[child].frameID = nil
            }
        } else if let last = existing.map(BoardGeometry.box(of:)).max(by: { $0.maxX < $1.maxX }) {
            origin = CGPoint(x: last.maxX + gap, y: last.minY)
            oldRight = last.maxX
            spanTop = last.minY
            spanBottom = last.maxY
        } else {
            let right = BoardGeometry.bounds(of: elements.filter { !$0.isDeleted })?.maxX
            origin = CGPoint(x: Double(right ?? -gap) + gap, y: 0)
            oldRight = nil
            spanTop = 0
            spanBottom = 0
        }

        let count = Double(missing.count)
        let width = count * cardSize.width + (count - 1) * gap
        let newRight = origin.x + width
        spanTop = min(spanTop, origin.y)
        spanBottom = max(spanBottom, origin.y + cardSize.height)
        var push: BoardPush?
        if let oldRight {
            let shift = oldRight == origin.x - gap ? width + gap : newRight - oldRight
            if shift > 0 {
                let room = BoardPush(from: oldRight, top: spanTop, bottom: spanBottom, distance: shift)
                for index in next.indices where room.covers(next[index]) { next[index].x += shift }
                push = room
            }
        }
        for (offset, flowID) in missing.enumerated() {
            let x = origin.x + Double(offset) * (cardSize.width + gap)
            next.append(BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: x, y: origin.y, width: cardSize.width,
                                                                          height: cardSize.height), ids: ids))
        }
        return (next, push)
    }
}
