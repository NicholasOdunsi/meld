import CoreGraphics
import Foundation

/// What a flow card remembers on the board: open or folded, which "+more" chips are open, the screen
/// it shows, and its folded size. Kept in the element's `customData`, so it saves with the Canvas.
public struct FlowCardState: Equatable, Sendable {
    public static let expandedKey = "orionFlowExpanded"
    public static let openSidesKey = "orionFlowOpenSides"
    public static let shownKey = "orionFlowShown"
    public static let foldedWidthKey = "orionFlowFoldedWidth"
    public static let foldedHeightKey = "orionFlowFoldedHeight"

    public let flowID: String
    public var expanded: Bool
    /// Node keys whose side screens are shown.
    public var openSides: [String]
    /// The node key the folded card shows. Nil means the start screen.
    public var shown: String?
    public var foldedSize: CGSize

    public init?(element: BoardElement) {
        guard element.kind == .embeddable, let flowID = BoardFactory.flowID(fromLink: element.link) else { return nil }
        let data = element.customData ?? [:]
        self.flowID = flowID
        expanded = data[Self.expandedKey]?.boolValue ?? false
        openSides = (data[Self.openSidesKey]?.arrayValue ?? []).compactMap(\.stringValue)
        shown = data[Self.shownKey]?.stringValue
        let width = data[Self.foldedWidthKey]?.doubleValue ?? element.width
        let height = data[Self.foldedHeightKey]?.doubleValue ?? element.height
        foldedSize = CGSize(width: max(width, 1), height: max(height, 1))
    }

    /// Writes the state back, keeping any other custom data the element has.
    public func write(to element: inout BoardElement) {
        var data = element.customData ?? [:]
        data[Self.expandedKey] = .bool(expanded)
        data[Self.openSidesKey] = .array(openSides.map(BoardValue.string))
        data[Self.shownKey] = shown.map(BoardValue.string) ?? .null
        data[Self.foldedWidthKey] = .numeric(Double(foldedSize.width))
        data[Self.foldedHeightKey] = .numeric(Double(foldedSize.height))
        element.customData = data
    }
}

/// Opening a flow card into its full map and folding it again. Whatever sits to its right moves over to
/// make room, and back. Callers run each change inside one `store.edit`, so it undoes in one step.
public enum FlowCardShift {
    /// Sizes the card to `size` and moves what sits to its right by the width gained (or lost): every live
    /// element whose bounds start at or right of the card's old right edge and overlap the card's taller span.
    public static func resize(cardID: String, to size: CGSize, in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }) else { return }
        let old = BoardGeometry.box(of: elements[index])
        let newWidth = Double(size.width)
        let newHeight = Double(size.height)
        let delta = newWidth - Double(old.width)
        if delta != 0 {
            let top = Double(old.minY)
            let bottom = top + max(Double(old.height), newHeight)
            let right = Double(old.maxX)
            for other in elements.indices where other != index && !elements[other].isDeleted {
                let bounds = BoardGeometry.bounds(of: elements[other])
                guard Double(bounds.minX) >= right, Double(bounds.maxY) > top, Double(bounds.minY) < bottom else { continue }
                elements[other].x += delta
                elements[other].touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
            }
        }
        elements[index].width = newWidth
        elements[index].height = newHeight
        elements[index].touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
    }

    /// Opens the card to `mapSize`, or folds it back to its folded size (`mapSize` is ignored then).
    public static func setExpanded(_ expanded: Bool, cardID: String, mapSize: CGSize,
                                   in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }),
              var state = FlowCardState(element: elements[index]), state.expanded != expanded else { return }
        state.expanded = expanded
        state.write(to: &elements[index])
        resize(cardID: cardID, to: expanded ? mapSize : state.foldedSize, in: &elements, ids: ids)
    }

    /// Changes which side screens an open card shows; the card takes the new map's size.
    public static func setOpenSides(_ openSides: [String], cardID: String, mapSize: CGSize,
                                    in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }),
              var state = FlowCardState(element: elements[index]), state.expanded else { return }
        state.openSides = openSides
        state.write(to: &elements[index])
        resize(cardID: cardID, to: mapSize, in: &elements, ids: ids)
    }

    /// Remembers `key` as the screen an open map is editing, and leaves the map open.
    /// A folded card ignores it: folding onto a screen is `show`.
    public static func choose(_ key: String, cardID: String, in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }),
              var state = FlowCardState(element: elements[index]), state.expanded else { return }
        state.shown = key
        state.write(to: &elements[index])
        elements[index].touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
    }

    /// Folds the card onto one of its screens (nil = the start screen).
    public static func show(_ key: String?, cardID: String, in elements: inout [BoardElement], ids: BoardIDs) {
        guard let index = elements.firstIndex(where: { $0.id == cardID && !$0.isDeleted }),
              var state = FlowCardState(element: elements[index]) else { return }
        let wasExpanded = state.expanded
        state.shown = key
        state.expanded = false
        state.write(to: &elements[index])
        if wasExpanded {
            resize(cardID: cardID, to: state.foldedSize, in: &elements, ids: ids)
        } else {
            elements[index].touch(nowMilliseconds: ids.nowMilliseconds(), nonce: ids.makeNonce())
        }
    }
}
