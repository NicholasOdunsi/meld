import CoreGraphics
import Foundation

public enum BoardGeometry {
    /// The element's own (unrotated) box in scene units. Lines, arrows and pen strokes use their points.
    public static func box(of element: BoardElement) -> CGRect {
        switch element.kind {
        case .line, .arrow, .freedraw:
            let points = element.points
            guard let first = points.first else { return CGRect(x: element.x, y: element.y, width: 0, height: 0) }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for point in points {
                minX = min(minX, point.x); maxX = max(maxX, point.x)
                minY = min(minY, point.y); maxY = max(maxY, point.y)
            }
            return CGRect(x: element.x + minX, y: element.y + minY, width: maxX - minX, height: maxY - minY)
        default:
            return CGRect(x: element.x, y: element.y, width: element.width, height: element.height).standardized
        }
    }

    /// Axis-aligned bounds including rotation.
    public static func bounds(of element: BoardElement) -> CGRect {
        let box = box(of: element)
        guard element.angle != 0 else { return box }
        let centre = CGPoint(x: box.midX, y: box.midY)
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                       CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
            .map { rotate($0, around: centre, by: element.angle) }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0, minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public static func bounds(of elements: [BoardElement]) -> CGRect? {
        elements.filter { !$0.isDeleted }.map { bounds(of: $0) }.reduce(nil) { partial, next in partial?.union(next) ?? next }
    }

    public static func rotate(_ point: CGPoint, around centre: CGPoint, by angle: Double) -> CGPoint {
        let s = sin(angle), c = cos(angle)
        let dx = Double(point.x - centre.x), dy = Double(point.y - centre.y)
        return CGPoint(x: Double(centre.x) + dx * c - dy * s, y: Double(centre.y) + dx * s + dy * c)
    }

    public static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> Double {
        let abx = Double(b.x - a.x), aby = Double(b.y - a.y)
        let apx = Double(p.x - a.x), apy = Double(p.y - a.y)
        let lengthSquared = abx * abx + aby * aby
        let t = lengthSquared == 0 ? 0 : max(0, min(1, (apx * abx + apy * aby) / lengthSquared))
        let cx = Double(a.x) + t * abx - Double(p.x), cy = Double(a.y) + t * aby - Double(p.y)
        return (cx * cx + cy * cy).squareRoot()
    }

    public static func contains(_ p: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// A line whose last point returns to its first is a closed shape (Orion's triangle).
    public static func isClosedLine(_ element: BoardElement) -> Bool {
        let points = element.points
        guard element.kind == .line, points.count >= 3, let first = points.first, let last = points.last else { return false }
        return hypot(first.x - last.x, first.y - last.y) < 1
    }

    public static func hitTest(_ point: CGPoint, _ element: BoardElement, tolerance: Double) -> Bool {
        guard !element.isDeleted else { return false }
        let box = box(of: element)
        let p = element.angle == 0 ? point : rotate(point, around: CGPoint(x: box.midX, y: box.midY), by: -element.angle)
        let reach = tolerance + element.strokeWidth / 2
        let filled = element.backgroundColor != "transparent"
        switch element.kind {
        case .rectangle:
            if filled { return box.insetBy(dx: -reach, dy: -reach).contains(p) }
            return near(p, outline: corners(box), reach: reach)
        case .diamond:
            let outline = [CGPoint(x: box.midX, y: box.minY), CGPoint(x: box.maxX, y: box.midY),
                           CGPoint(x: box.midX, y: box.maxY), CGPoint(x: box.minX, y: box.midY)]
            return (filled && contains(p, polygon: outline)) || near(p, outline: outline, reach: reach)
        case .ellipse:
            let rx = max(Double(box.width) / 2, 0.5), ry = max(Double(box.height) / 2, 0.5)
            let nx = (Double(p.x) - Double(box.midX)) / rx, ny = (Double(p.y) - Double(box.midY)) / ry
            let r = (nx * nx + ny * ny).squareRoot()
            let slack = reach / min(rx, ry)
            return filled ? r <= 1 + slack : abs(r - 1) <= slack
        case .line, .arrow, .freedraw:
            let points = element.points.map { CGPoint(x: element.x + $0.x, y: element.y + $0.y) }
            guard let first = points.first else { return false }
            if points.count == 1 { return hypot(Double(p.x - first.x), Double(p.y - first.y)) <= reach }
            if filled, isClosedLine(element), contains(p, polygon: points) { return true }
            for index in 1..<points.count where distance(from: p, toSegment: points[index - 1], points[index]) <= reach {
                return true
            }
            return false
        case .frame:
            if near(p, outline: corners(box), reach: reach) { return true }
            let labelHeight = max(24, tolerance * 4)
            let label = CGRect(x: box.minX, y: box.minY - labelHeight, width: max(80, min(Double(box.width), 240)), height: labelHeight)
            return label.contains(p)
        default:
            return box.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        }
    }

    /// The id of the last-drawn (topmost) element under `point`.
    public static func topmostHit(_ point: CGPoint, in elements: [BoardElement], tolerance: Double) -> String? {
        elements.last { hitTest(point, $0, tolerance: tolerance) }?.id
    }

    /// Ids of elements whose bounds sit wholly inside `rect`, in drawing order.
    public static func ids(inside rect: CGRect, of elements: [BoardElement]) -> [String] {
        let area = rect.standardized
        return elements.filter { !$0.isDeleted && area.contains(bounds(of: $0)) }.map(\.id)
    }

    private static func corners(_ box: CGRect) -> [CGPoint] {
        [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
         CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
    }

    private static func near(_ p: CGPoint, outline: [CGPoint], reach: Double) -> Bool {
        guard let last = outline.last else { return false }
        var previous = last
        for point in outline {
            if distance(from: p, toSegment: previous, point) <= reach { return true }
            previous = point
        }
        return false
    }
}
