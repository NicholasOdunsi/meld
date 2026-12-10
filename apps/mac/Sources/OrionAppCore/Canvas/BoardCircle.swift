import CoreGraphics
import Foundation

/// Something a circle on the native board landed on, in words an agent can read.
public struct CircledThing: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case shape(id: String)
        case screen(id: String)
        case starPreview(taskID: String)
        case pageElement(path: [Int], src: String?)
    }

    public let kind: Kind
    /// Plain words for the agent, for example a rectangle labelled “Sign in”.
    public let description: String

    public init(kind: Kind, description: String) {
        self.kind = kind
        self.description = description
    }
}

/// Which board elements a circle covers, and how to name them.
public enum BoardCircle {
    /// Board elements whose bounds overlap `sceneRect`, topmost first. Later elements are on top, same as `BoardGeometry.topmostHit`. At most five.
    public static func shapes(in sceneRect: CGRect, elements: [BoardElement]) -> [CircledThing] {
        let area = sceneRect.standardized
        guard area.width > 0, area.height > 0, area.minX.isFinite, area.minY.isFinite else { return [] }
        var found: [CircledThing] = []
        for element in elements.reversed() where !element.isDeleted {
            guard overlaps(BoardGeometry.bounds(of: element), area) else { continue }
            found.append(CircledThing(kind: kind(of: element), description: describe(element, in: elements)))
            if found.count == 5 { break }
        }
        return found
    }

    public static func describe(_ element: BoardElement, in elements: [BoardElement]) -> String {
        describe(element, in: elements, nested: false)
    }

    private static func describe(_ element: BoardElement, in elements: [BoardElement], nested: Bool) -> String {
        switch element.kind {
        case .rectangle: return labelled("a rectangle", element, elements)
        case .ellipse: return labelled("an ellipse", element, elements)
        case .diamond: return labelled("a diamond", element, elements)
        case .text: return "text \(quote(clip(element.text)))"
        case .arrow:
            // One level: an arrow's ends are named, and an arrow used as an end is not expanded again.
            if nested { return "an arrow" }
            let start = endpoint(element.startBinding, in: elements)
            let end = endpoint(element.endBinding, in: elements)
            return "an arrow from \(start) to \(end)"
        case .frame:
            return "the \(quote(named(element.name) ?? "")) area"
        case .embeddable:
            guard let id = BoardFactory.screenID(fromLink: element.link) else { return "an embeddable" }
            return "the screen \(quote(named(element.name) ?? id))"
        case .image: return "a picture"
        case .freedraw: return "a drawing"
        case .line: return BoardGeometry.isClosedLine(element) ? "a triangle" : "a line"
        case .other(let raw): return "a \(raw)"
        }
    }

    private static func kind(of element: BoardElement) -> CircledThing.Kind {
        if element.kind == .embeddable, let id = BoardFactory.screenID(fromLink: element.link) {
            return .screen(id: id)
        }
        if element.kind == .frame, let taskID = PreviewSizes.taskID(of: element.id) {
            return .starPreview(taskID: taskID)
        }
        return .shape(id: element.id)
    }

    private static func labelled(_ name: String, _ element: BoardElement, _ elements: [BoardElement]) -> String {
        guard let text = label(of: element.id, in: elements) else { return name }
        return "\(name) labelled \(quote(text))"
    }

    /// The first live text element bound to `containerID`.
    private static func label(of containerID: String, in elements: [BoardElement]) -> String? {
        for element in elements where !element.isDeleted && element.kind == .text && element.containerID == containerID {
            let text = clip(element.text)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        }
        return nil
    }

    /// A missing binding is an end that was never attached to a shape.
    private static func endpoint(_ binding: BoardBinding?, in elements: [BoardElement]) -> String {
        guard let binding, let element = elements.first(where: { !$0.isDeleted && $0.id == binding.elementID }) else {
            return "an open end"
        }
        return describe(element, in: elements, nested: true)
    }

    private static func named(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    private static func clip(_ text: String) -> String {
        let flat = text.replacing("\n", with: " ").replacing("\r", with: " ")
        return String(flat.prefix(60))
    }

    private static func quote(_ text: String) -> String {
        "\u{201C}\(text)\u{201D}"
    }

    private static func overlaps(_ bounds: CGRect, _ area: CGRect) -> Bool {
        let width = min(bounds.maxX, area.maxX) - max(bounds.minX, area.minX)
        let height = min(bounds.maxY, area.maxY) - max(bounds.minY, area.minY)
        return width > 0 && height > 0
    }
}
