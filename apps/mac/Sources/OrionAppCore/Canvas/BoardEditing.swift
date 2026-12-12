import CoreGraphics
import Foundation

public enum BoardEditing {
    /// The selection plus what travels with it: the rest of its groups, a frame's children, a shape's text label.
    public static func expanded(_ ids: Set<String>, in elements: [BoardElement]) -> Set<String> {
        var result = ids
        let groups = Set(elements.filter { ids.contains($0.id) }.flatMap(\.groupIDs))
        if !groups.isEmpty {
            for element in elements where !element.isDeleted && !groups.isDisjoint(with: element.groupIDs) { result.insert(element.id) }
        }
        let frames = Set(elements.filter { result.contains($0.id) && $0.kind == .frame }.map(\.id))
        for element in elements where !element.isDeleted {
            if let frame = element.frameID, frames.contains(frame) { result.insert(element.id) }
        }
        for element in elements where !element.isDeleted {
            if let container = element.containerID, result.contains(container) { result.insert(element.id) }
        }
        return result
    }

    public static func move(_ ids: Set<String>, by delta: CGSize, in elements: inout [BoardElement], ids makers: BoardIDs) {
        guard delta != .zero else { return }
        let dx = Double(delta.width), dy = Double(delta.height)
        let moving = expanded(ids, in: elements)
        for index in elements.indices where moving.contains(elements[index].id) {
            elements[index].x += dx
            elements[index].y += dy
            elements[index].touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
        }
        // An arrow that stays put but is tied to something that moved follows it at that end.
        for index in elements.indices where elements[index].kind == .arrow && !moving.contains(elements[index].id) {
            var arrow = elements[index]
            var changed = false
            if let start = arrow.startBinding, moving.contains(start.elementID) { moveEndpoint(&arrow, atStart: true, dx: dx, dy: dy); changed = true }
            if let end = arrow.endBinding, moving.contains(end.elementID) { moveEndpoint(&arrow, atStart: false, dx: dx, dy: dy); changed = true }
            if changed {
                arrow.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
                elements[index] = arrow
            }
        }
    }

    /// Puts one element into `rect` (scene units, unrotated). Lines and pen strokes scale their points.
    ///
    /// Text scales its font with the drag (the larger of the width and height ratios), then the box
    /// snaps to `measureText` of the text at the new size: the frame hugs the letters, not the drag
    /// rectangle. An edge that did not move in the drag (right, bottom) stays put. This module can't
    /// import AppKit, so the app passes the measurer in. Without one, text takes the drag rectangle.
    public static func resize(_ id: String, to rect: CGRect, in elements: inout [BoardElement], ids makers: BoardIDs,
                              measureText: ((BoardElement) -> CGSize)? = nil) {
        guard let index = elements.firstIndex(where: { $0.id == id }) else { return }
        var element = elements[index]
        let target = rect.standardized
        let old = BoardGeometry.box(of: element)
        switch element.kind {
        case .line, .arrow, .freedraw:
            let sx = old.width > 0 ? Double(target.width / old.width) : 1
            let sy = old.height > 0 ? Double(target.height / old.height) : 1
            let mapped = element.points.map { point in
                BoardPoint(x: Double(target.minX) + (element.x + point.x - Double(old.minX)) * sx,
                           y: Double(target.minY) + (element.y + point.y - Double(old.minY)) * sy)
            }
            guard let first = mapped.first else { return }
            element.x = first.x
            element.y = first.y
            element.points = mapped.map { BoardPoint(x: $0.x - first.x, y: $0.y - first.y) }
            normalizeLinear(&element)
        case .text:
            guard let measureText else {
                if old.height > 0 { element.fontSize = min(200, max(8, element.fontSize * Double(target.height / old.height))) }
                element.x = Double(target.minX)
                element.y = Double(target.minY)
                element.width = Double(target.width)
                element.height = Double(target.height)
                break
            }
            // Scale from what the text measures now, so a box left loose by an older edit doesn't skew the size.
            let current = measureText(element)
            var scale = 0.0
            if current.width > 0 { scale = Double(target.width / current.width) }
            if current.height > 0 { scale = max(scale, Double(target.height / current.height)) }
            if scale > 0 { element.fontSize = min(200, max(8, element.fontSize * scale)) }
            let size = measureText(element)
            let epsilon: CGFloat = 0.001
            let keepRight = abs(target.maxX - old.maxX) < epsilon && abs(target.minX - old.minX) >= epsilon
            let keepBottom = abs(target.maxY - old.maxY) < epsilon && abs(target.minY - old.minY) >= epsilon
            element.x = Double(keepRight ? old.maxX - size.width : target.minX)
            element.y = Double(keepBottom ? old.maxY - size.height : target.minY)
            element.width = Double(size.width)
            element.height = Double(size.height)
        default:
            element.x = Double(target.minX)
            element.y = Double(target.minY)
            element.width = Double(target.width)
            element.height = Double(target.height)
        }
        element.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
        elements[index] = element
    }

    /// Removes elements and their text labels. A deleted frame's children stay, outside any frame.
    public static func delete(_ ids: Set<String>, in elements: inout [BoardElement], ids makers: BoardIDs) {
        var gone = ids
        for element in elements { if let container = element.containerID, ids.contains(container) { gone.insert(element.id) } }
        elements.removeAll { gone.contains($0.id) }
        for index in elements.indices {
            var element = elements[index]
            var changed = false
            if let frame = element.frameID, gone.contains(frame) { element.frameID = nil; changed = true }
            if let start = element.startBinding, gone.contains(start.elementID) { element.startBinding = nil; changed = true }
            if let end = element.endBinding, gone.contains(end.elementID) { element.endBinding = nil; changed = true }
            let kept = element.boundElements.filter { !gone.contains($0.id) }
            if kept.count != element.boundElements.count { element.boundElements = kept; changed = true }
            if changed {
                element.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
                elements[index] = element
            }
        }
    }

    /// Copies the selection (with its groups, frame children and labels) and returns the ids of the copies of `ids`.
    public static func duplicate(_ ids: Set<String>, in elements: inout [BoardElement],
                                 offset: CGSize = CGSize(width: 16, height: 16), ids makers: BoardIDs) -> Set<String> {
        let copying = expanded(ids, in: elements)
        var newID: [String: String] = [:]
        var newGroup: [String: String] = [:]
        for element in elements where copying.contains(element.id) {
            newID[element.id] = makers.makeID()
            for group in element.groupIDs where newGroup[group] == nil { newGroup[group] = makers.makeID() }
        }
        var copies: [BoardElement] = []
        for element in elements where copying.contains(element.id) {
            guard let id = newID[element.id] else { continue }
            var copy = element.copy(id: id)
            copy.x += Double(offset.width)
            copy.y += Double(offset.height)
            if let frame = copy.frameID { copy.frameID = newID[frame] ?? frame }
            if let container = copy.containerID { copy.containerID = newID[container] }
            copy.groupIDs = copy.groupIDs.map { newGroup[$0] ?? $0 }
            copy.startBinding = copy.startBinding.flatMap { binding in
                newID[binding.elementID].map { BoardBinding(elementID: $0, focus: binding.focus, gap: binding.gap) }
            }
            copy.endBinding = copy.endBinding.flatMap { binding in
                newID[binding.elementID].map { BoardBinding(elementID: $0, focus: binding.focus, gap: binding.gap) }
            }
            copy.boundElements = copy.boundElements.compactMap { ref in newID[ref.id].map { BoardBoundRef(id: $0, type: ref.type) } }
            copy.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
            copies.append(copy)
        }
        elements.append(contentsOf: copies)
        return Set(ids.compactMap { newID[$0] })
    }

    public static func bringToFront(_ ids: Set<String>, in elements: inout [BoardElement]) {
        let moving = elements.filter { ids.contains($0.id) }
        elements.removeAll { ids.contains($0.id) }
        elements.append(contentsOf: moving)
    }

    public static func sendToBack(_ ids: Set<String>, in elements: inout [BoardElement]) {
        let moving = elements.filter { ids.contains($0.id) }
        elements.removeAll { ids.contains($0.id) }
        elements.insert(contentsOf: moving, at: 0)
    }

    /// Applies a style change. A new font size also refits text to `measureText` (the app measures; this
    /// module can't import AppKit), keeping its top-left corner, or its centre when it labels a shape.
    public static func apply(_ change: BoardStyleChange, to ids: Set<String>, in elements: inout [BoardElement], ids makers: BoardIDs,
                             measureText: ((BoardElement) -> CGSize)? = nil) {
        for index in elements.indices where ids.contains(elements[index].id) {
            var element = elements[index]
            let controls = BoardControls.applicable(to: element)
            switch change {
            case .fill(let colour):
                guard controls.fill else { continue }
                element.backgroundColor = colour ?? "transparent"
                if colour != nil { element.fillStyle = "solid" }
            case .stroke(let colour):
                guard controls.stroke else { continue }
                element.strokeColor = colour
            case .strokeWidth(let width):
                guard controls.thickness else { continue }
                element.strokeWidth = min(8, max(1, width))
            case .strokeStyle(let style):
                guard controls.style, ["solid", "dashed", "dotted"].contains(style) else { continue }
                element.strokeStyle = style
            case .rounded(let rounded):
                guard controls.corners else { continue }
                element.roundness = rounded ? 3 : nil
            case .cornerRadius(let radius):
                guard controls.corners else { continue }
                element.setCornerRadius(radius)
            case .opacity(let opacity):
                guard controls.opacity else { continue }
                element.opacity = min(100, max(0, opacity))
            case .fontSize(let size):
                guard controls.fontSize else { continue }
                element.fontSize = min(200, max(8, size))
                refit(&element, measureText: measureText)
            case .fontFamily(let family):
                guard controls.fontSize, BoardFont(rawValue: family) != nil else { continue }
                element.fontFamily = family
                refit(&element, measureText: measureText)
            case .textAlign(let align):
                guard controls.fontSize, ["left", "center", "right"].contains(align) else { continue }
                element.textAlign = align
                if let container = element.containerID.flatMap({ id in elements.first { $0.id == id && !$0.isDeleted } }) {
                    alignLabel(&element, in: container)
                }
            }
            element.touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
            elements[index] = element
        }
    }

    /// A text element's box follows its words. A shape's label stays centred where it was.
    private static func refit(_ element: inout BoardElement, measureText: ((BoardElement) -> CGSize)?) {
        guard element.kind == .text, let measureText else { return }
        let old = BoardGeometry.box(of: element)
        let fitted = measureText(element)
        element.width = Double(fitted.width)
        element.height = Double(fitted.height)
        if element.containerID != nil {
            element.x = Double(old.midX - fitted.width / 2)
            element.y = Double(old.midY - fitted.height / 2)
        }
    }

    /// Places a shape's label across its shape the way Excalidraw's `computeBoundTextPosition` does:
    /// inside a 5-point padding, narrowed for ellipses and diamonds. Arrow labels stay at the midpoint.
    private static func alignLabel(_ label: inout BoardElement, in container: BoardElement) {
        let padding = 5.0
        let width = container.width
        let inset: Double, usable: Double
        switch container.kind {
        case .rectangle: (inset, usable) = (0, width)
        case .ellipse: (inset, usable) = ((width - width / 2 * 2.0.squareRoot()) / 2, (width / 2 * 2.0.squareRoot()).rounded())
        case .diamond: (inset, usable) = (width / 4, (width / 2).rounded())
        default: return
        }
        let left = container.x + padding + inset
        let room = usable - padding * 2
        label.x = switch label.textAlign {
        case "center": left + (room - label.width) / 2
        case "right": left + room - label.width
        default: left
        }
    }

    /// Puts each element of `ids` in the topmost frame its centre lands in, or takes it out of any frame.
    public static func assignFrames(_ ids: Set<String>, in elements: inout [BoardElement], ids makers: BoardIDs) {
        let frames = elements.filter { $0.kind == .frame && !$0.isDeleted }
        for index in elements.indices where ids.contains(elements[index].id) && elements[index].kind != .frame {
            let bounds = BoardGeometry.bounds(of: elements[index])
            let centre = CGPoint(x: bounds.midX, y: bounds.midY)
            let target = frames.last { BoardGeometry.box(of: $0).contains(centre) }?.id
            if elements[index].frameID != target {
                elements[index].frameID = target
                elements[index].touch(nowMilliseconds: makers.nowMilliseconds(), nonce: makers.makeNonce())
            }
        }
    }

    /// Sets width and height of a line, arrow or pen stroke from its points.
    public static func normalizeLinear(_ element: inout BoardElement) {
        let points = element.points
        guard !points.isEmpty else { return }
        let xs = points.map(\.x), ys = points.map(\.y)
        element.width = (xs.max() ?? 0) - (xs.min() ?? 0)
        element.height = (ys.max() ?? 0) - (ys.min() ?? 0)
    }

    private static func moveEndpoint(_ element: inout BoardElement, atStart: Bool, dx: Double, dy: Double) {
        var points = element.points
        guard points.count >= 2 else { return }
        if atStart {
            // Points are measured from the first one: move the element, pull the others back.
            element.x += dx
            element.y += dy
            for index in 1..<points.count { points[index].x -= dx; points[index].y -= dy }
        } else {
            points[points.count - 1].x += dx
            points[points.count - 1].y += dy
        }
        element.points = points
        normalizeLinear(&element)
    }
}
