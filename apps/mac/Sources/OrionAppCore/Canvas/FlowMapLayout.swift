import CoreGraphics
import Foundation

/// The full-flow map in a flow card's own space (the card's top-left is 0,0), with every screen at the
/// card's folded size: the main path in a row, side screens in smaller rows below, "+N more" chips for
/// side screens not shown, and the arrows between them.
public struct FlowMapLayout: Equatable, Sendable {
    public struct NodeBox: Equatable, Sendable {
        public let key: String
        public let rect: CGRect
        public let isSide: Bool
    }

    public struct Chip: Equatable, Sendable {
        /// The node whose side screens this stands for.
        public let from: String
        public let count: Int
        public let rect: CGRect
        public var title: String { "+\(count) more" }
    }

    public struct EdgePath: Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String
        public let isSide: Bool
        public let start: CGPoint
        public let end: CGPoint
        /// Cubic control points; nil for a straight arrow.
        public let control1: CGPoint?
        public let control2: CGPoint?
        public let labelPoint: CGPoint
    }

    public static let gapRatio = 0.55
    public static let sideScale = 0.8
    public static let arrowHeightRatio = 0.62
    /// How far a main arrow's label sits above the arrow.
    public static let labelLift = 14.0
    public static let rowGapRatio = 0.25
    public static let sideGapRatio = 0.2
    public static let chipSize = CGSize(width: 112, height: 32)
    public static let chipGap = 16.0
    /// Below this zoom only the arrows show.
    public static let labelMinZoom = 0.4

    public let nodes: [NodeBox]
    public let chips: [Chip]
    public let edges: [EdgePath]
    public let size: CGSize

    public static func showsLabels(atZoom zoom: Double) -> Bool { zoom >= labelMinZoom }

    public func node(_ key: String) -> NodeBox? { nodes.first { $0.key == key } }

    public static func layout(flow: PrototypeFlow, openSides: Set<String>, frameSize: CGSize) -> FlowMapLayout {
        let w = max(Double(frameSize.width), 1)
        let h = max(Double(frameSize.height), 1)
        var boxes: [NodeBox] = []
        var rects: [String: CGRect] = [:]
        for (index, item) in flow.main.enumerated() {
            let rect = CGRect(x: Double(index) * (w + gapRatio * w), y: 0, width: w, height: h)
            boxes.append(NodeBox(key: item.key, rect: rect, isSide: false))
            rects[item.key] = rect
        }

        let sideWidth = w * sideScale
        let sideHeight = h * sideScale
        let sideGap = sideGapRatio * sideWidth
        var chips: [Chip] = []
        var parents = flow.main.map(\.key)
        var rowTop = h + rowGapRatio * h
        while !parents.isEmpty {
            var next: [String] = []
            var rowRight: Double?
            var rowBottom = rowTop
            for parent in parents {
                guard let parentRect = rects[parent] else { continue }
                let children = flow.sides(of: parent)
                guard !children.isEmpty else { continue }
                guard openSides.contains(parent) else {
                    let chip = CGRect(x: Double(parentRect.midX) - Double(chipSize.width) / 2,
                                      y: Double(parentRect.maxY) + chipGap,
                                      width: Double(chipSize.width), height: Double(chipSize.height))
                    chips.append(Chip(from: parent, count: children.count, rect: chip))
                    continue
                }
                var x = max(Double(parentRect.minX), rowRight.map { $0 + sideGap } ?? -Double.greatestFiniteMagnitude)
                for child in children {
                    let rect = CGRect(x: x, y: rowTop, width: sideWidth, height: sideHeight)
                    boxes.append(NodeBox(key: child.key, rect: rect, isSide: true))
                    rects[child.key] = rect
                    next.append(child.key)
                    x += sideWidth + sideGap
                    rowRight = Double(rect.maxX)
                    rowBottom = max(rowBottom, Double(rect.maxY))
                }
            }
            parents = next
            rowTop = rowBottom + rowGapRatio * h
        }

        let mainKeys = Set(flow.main.map(\.key))
        var paths: [EdgePath] = []
        for edge in flow.edges {
            guard let a = rects[edge.from], let b = rects[edge.to] else { continue }
            if mainKeys.contains(edge.from) && mainKeys.contains(edge.to) {
                let y = Double(a.minY) + arrowHeightRatio * h
                let forward = b.minX >= a.maxX
                let start = CGPoint(x: forward ? a.maxX : a.minX, y: y)
                let end = CGPoint(x: forward ? b.minX : b.maxX, y: y)
                let label = CGPoint(x: (start.x + end.x) / 2, y: y - labelLift)
                paths.append(EdgePath(from: edge.from, to: edge.to, label: edge.label, isSide: edge.isSide,
                                      start: start, end: end, control1: nil, control2: nil, labelPoint: label))
            } else if edge.isSide {
                paths.append(curve(edge, from: CGPoint(x: a.midX, y: a.maxY), to: CGPoint(x: b.midX, y: b.minY)))
            } else {
                // A side screen leading back up: from its top to the target's bottom.
                paths.append(curve(edge, from: CGPoint(x: a.midX, y: a.minY), to: CGPoint(x: b.midX, y: b.maxY)))
            }
        }

        let all = boxes.map(\.rect) + chips.map(\.rect)
        let width = all.map { Double($0.maxX) }.max() ?? w
        let height = all.map { Double($0.maxY) }.max() ?? h
        return FlowMapLayout(nodes: boxes, chips: chips, edges: paths, size: CGSize(width: width, height: height))
    }

    /// A cubic that leaves and arrives vertically. Its midpoint, where the label sits, is halfway between the ends.
    private static func curve(_ edge: PrototypeFlow.Edge, from start: CGPoint, to end: CGPoint) -> EdgePath {
        let midY = (start.y + end.y) / 2
        return EdgePath(from: edge.from, to: edge.to, label: edge.label, isSide: edge.isSide, start: start, end: end,
                        control1: CGPoint(x: start.x, y: midY), control2: CGPoint(x: end.x, y: midY),
                        labelPoint: CGPoint(x: (start.x + end.x) / 2, y: midY))
    }
}
