import CoreGraphics
import Foundation

/// Corner radius for rectangles, stored the way Excalidraw stores it so the website draws the same shape.
///
/// A sharp rectangle has `roundness: null`. A rounded one has `roundness: {type: 3}` (Excalidraw's own
/// Rounded button), which draws a 32 radius, or `{type: 3, value: N}` for a radius of N. Excalidraw never
/// lets a radius pass a quarter of the shorter side, and `drawnRadius` follows the same rule.
public enum BoardCorners {
    /// The radius Excalidraw uses when `roundness` carries no `value`.
    public static let defaultRadius = 32.0
    /// The panel's largest radius. A shape's own size caps what is drawn.
    public static let maxRadius = 200.0
    /// Excalidraw's adaptive roundness type.
    static let adaptive = 3
    private static let proportion = 0.25

    /// The radius the panel shows. 0 is square. Proportional (type 1 or 2) corners show what they draw.
    public static func radius(of element: BoardElement) -> Double {
        guard let object = element.raw["roundness"]?.objectValue, let type = object["type"]?.intValue else { return 0 }
        if type == adaptive {
            let stored = object["value"]?.doubleValue ?? defaultRadius
            return stored.isFinite && stored > 0 ? stored : defaultRadius
        }
        let box = BoardGeometry.box(of: element)
        return proportion * Double(min(box.width, box.height))
    }

    /// The radius to draw, the same as Excalidraw: the stored radius, never over a quarter of the shorter side.
    public static func drawnRadius(of element: BoardElement, in box: CGRect) -> Double {
        guard element.roundness != nil else { return 0 }
        let cap = proportion * Double(min(box.width, box.height))
        guard element.roundness == adaptive else { return cap }
        return min(radius(of: element), cap)
    }

    /// Clamps to 0...maxRadius. Not a number counts as 0.
    public static func clamped(_ radius: Double) -> Double {
        radius.isFinite ? min(maxRadius, max(0, radius)) : 0
    }

    /// The `roundness` value to store. Nil for square. The default radius is written as plain `{type: 3}`, as the website does.
    public static func roundness(forRadius radius: Double) -> BoardValue? {
        let value = clamped(radius).rounded()
        guard value > 0 else { return nil }
        if value == defaultRadius { return .object(["type": .int(adaptive)]) }
        return .object(["type": .int(adaptive), "value": .numeric(value)])
    }
}
