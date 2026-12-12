import CoreGraphics
import Foundation

/// A finished Waly drawing. Field names match the web result so the JSON decodes unchanged.
public struct WalyDrawingSpec: Decodable, Equatable, Sendable {
    public struct Node: Decodable, Equatable, Sendable {
        public let id: String
        public let label: String
        public let shape: String
        public let column: Int
        public let row: Int
    }

    public struct Edge: Decodable, Equatable, Sendable {
        public let from: String
        public let to: String
        public let label: String?
    }

    public let title: String
    public let nodes: [Node]
    public let edges: [Edge]
}

/// What `readWalyDrawing` answered. "error" and anything unreadable are `.failed`.
public enum WalyDrawingFetch: Equatable, Sendable {
    case pending
    case ready(WalyDrawingSpec)
    case failed

    public static func parse(_ json: String) -> WalyDrawingFetch {
        struct Envelope: Decodable {
            var status: String
            var drawing: WalyDrawingSpec?
        }
        guard let data = json.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else { return .failed }
        switch envelope.status {
        case "pending": return .pending
        case "ready":
            guard let drawing = envelope.drawing else { return .failed }
            return .ready(drawing)
        default: return .failed
        }
    }
}

/// The web's drawing layout (`waly-drawing-layout.ts`), as board elements.
public enum WalyDrawingLayout {
    public static func anchorID(taskID: String) -> String { "waly-\(taskID):title" }

    /// Title, each node with its label, and each arrow with its label. Origin is the title's top-left.
    public static func elements(taskID: String, drawing: WalyDrawingSpec, ids: BoardIDs) -> [BoardElement] {
        struct NodeBox {
            var specID: String
            var elementID: String
            var column: Int
            var row: Int
            var rect: CGRect
        }
        var elements = [titleElement(drawing.title, taskID: taskID, ids: ids)]
        let firstColumn = drawing.nodes.map(\.column).min() ?? 0
        let firstRow = drawing.nodes.map(\.row).min() ?? 0
        var boxes: [NodeBox] = []
        for node in drawing.nodes {
            let rect = CGRect(
                x: CGFloat(Double(node.column - firstColumn) * columnStep),
                y: CGFloat(nodeTop + Double(node.row - firstRow) * rowStep),
                width: CGFloat(nodeWidth), height: CGFloat(nodeHeight))
            var style = BoardStyle()
            if node.shape == "note" { style.strokeStyle = "dashed" }
            let elementID = nodeID(taskID, node.id)
            var shape = BoardFactory.shape(shapeKind(node.shape), rect: rect, style: style, ids: ids).copy(id: elementID)
            let text = boundLabel(node.label, centeredAt: CGPoint(x: rect.midX, y: rect.midY), fontSize: nodeFont,
                                   containerID: elementID, ids: ids)
            shape.boundElements = [BoardBoundRef(id: text.id, type: "text")]
            boxes.append(NodeBox(specID: node.id, elementID: elementID, column: node.column, row: node.row, rect: rect))
            elements.append(shape)
            elements.append(text)
        }
        for edge in drawing.edges {
            guard let from = boxes.first(where: { $0.specID == edge.from }),
                  let to = boxes.first(where: { $0.specID == edge.to }) else { continue }
            let ends = arrowEnds(
                from: (rect: from.rect, column: from.column, row: from.row),
                to: (rect: to.rect, column: to.column, row: to.row))
            let edgeID = "waly-\(taskID):edge:\(edge.from):\(edge.to)"
            var arrow = BoardFactory.linear(.arrow, from: ends.start, to: ends.end, style: BoardStyle(), ids: ids).copy(id: edgeID)
            arrow.startBinding = BoardBinding(elementID: from.elementID, focus: 0, gap: bindingGap)
            arrow.endBinding = BoardBinding(elementID: to.elementID, focus: 0, gap: bindingGap)
            if let caption = edge.label, !caption.isEmpty {
                let mid = CGPoint(x: (ends.start.x + ends.end.x) / 2, y: (ends.start.y + ends.end.y) / 2)
                let text = boundLabel(caption, centeredAt: mid, fontSize: edgeFont, containerID: edgeID, ids: ids)
                arrow.boundElements = [BoardBoundRef(id: text.id, type: "text")]
                elements.append(arrow)
                elements.append(text)
            } else {
                elements.append(arrow)
            }
            let arrowRef = BoardBoundRef(id: edgeID, type: "arrow")
            bind(arrowRef, on: from.elementID, elements: &elements)
            bind(arrowRef, on: to.elementID, elements: &elements)
        }
        return elements
    }

    /// Where to put a block of `size` near `origin` without overlapping `occupied`. Same candidates as the web.
    public static func position(near origin: CGPoint, size: CGSize, occupied: [CGRect]) -> CGPoint {
        let originX = Double(origin.x), originY = Double(origin.y)
        if occupied.isEmpty { return CGPoint(x: CGFloat(originX), y: CGFloat(originY)) }
        let left = occupied.map { Double($0.minX) }.min() ?? originX
        let top = occupied.map { Double($0.minY) }.min() ?? originY
        let right = occupied.map { Double($0.maxX) }.max() ?? originX
        let bottom = occupied.map { Double($0.maxY) }.max() ?? originY
        let width = Double(size.width), height = Double(size.height)
        let candidates = [
            (originX, originY),
            (right + margin, originY),
            (originX, bottom + margin),
            (left - margin - width, originY),
            (originX, top - margin - height),
        ]
        let free = candidates.filter { candidate in
            let (x, y) = candidate
            return occupied.allSatisfy { rect in
                x + width + margin <= Double(rect.minX) || x - margin >= Double(rect.maxX)
                    || y + height + margin <= Double(rect.minY) || y - margin >= Double(rect.maxY)
            }
        }
        let chosen = free.min { a, b in
            hypot(a.0 - originX, a.1 - originY) < hypot(b.0 - originX, b.1 - originY)
        } ?? (right + margin, originY)
        return CGPoint(x: CGFloat(chosen.0), y: CGFloat(chosen.1))
    }

    /// `elements` shifted so the block's top-left sits at `position` for the board that's already there.
    public static func placed(taskID: String, drawing: WalyDrawingSpec, near: CGPoint, existing: [BoardElement], ids: BoardIDs) -> [BoardElement] {
        let laid = elements(taskID: taskID, drawing: drawing, ids: ids)
        let bounds = BoardGeometry.bounds(of: laid) ?? .zero
        let spot = position(near: near, size: bounds.size, occupied: occupiedRects(in: existing))
        return translated(laid, dx: Double(spot.x - bounds.minX), dy: Double(spot.y - bounds.minY))
    }

    /// Elements to append for this task. Empty when the title anchor is already on the board, deleted or not.
    public static func additions(taskID: String, drawing: WalyDrawingSpec, near: CGPoint, existing: [BoardElement], ids: BoardIDs) -> [BoardElement] {
        if existing.contains(where: { $0.id == anchorID(taskID: taskID) }) { return [] }
        return placed(taskID: taskID, drawing: drawing, near: near, existing: existing, ids: ids)
    }

    // MARK: Layout numbers (the web file)

    private static let nodeWidth = 240.0
    private static let nodeHeight = 120.0
    private static let columnStep = 340.0
    private static let rowStep = 210.0
    private static let nodeTop = 64.0
    private static let margin = 80.0
    private static let titleFont = 26.0
    private static let nodeFont = 18.0
    private static let edgeFont = 16.0
    private static let bindingGap = 4.0

    private static func nodeID(_ taskID: String, _ id: String) -> String { "waly-\(taskID):node:\(id)" }

    private static func shapeKind(_ shape: String) -> BoardElementKind {
        switch shape {
        case "decision": .diamond
        case "terminal": .ellipse
        default: .rectangle
        }
    }

    /// Width is the longest line, height is the line count. Excalidraw remeasures on load.
    private static func textSize(_ text: String, fontSize: Double) -> CGSize {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let longest = lines.map(\.count).max() ?? 0
        return CGSize(
            width: CGFloat(Double(max(1, longest)) * fontSize * 0.6),
            height: CGFloat(Double(lines.count) * fontSize * 1.25))
    }

    private static func titleElement(_ title: String, taskID: String, ids: BoardIDs) -> BoardElement {
        var style = BoardStyle()
        style.fontSize = titleFont
        return BoardFactory.text(title, at: .zero, size: textSize(title, fontSize: titleFont), style: style, ids: ids)
            .copy(id: anchorID(taskID: taskID))
    }

    private static func boundLabel(_ text: String, centeredAt center: CGPoint, fontSize: Double, containerID: String, ids: BoardIDs) -> BoardElement {
        let size = textSize(text, fontSize: fontSize)
        let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        var style = BoardStyle()
        style.fontSize = fontSize
        var element = BoardFactory.text(text, at: origin, size: size, style: style, ids: ids)
        element.containerID = containerID
        element.textAlign = "center"
        element.verticalAlign = "middle"
        return element
    }

    private static func arrowEnds(from: (rect: CGRect, column: Int, row: Int), to: (rect: CGRect, column: Int, row: Int)) -> (start: CGPoint, end: CGPoint) {
        if to.column > from.column {
            return (CGPoint(x: from.rect.maxX, y: from.rect.midY), CGPoint(x: to.rect.minX, y: to.rect.midY))
        }
        if to.row > from.row {
            return (CGPoint(x: from.rect.midX, y: from.rect.maxY), CGPoint(x: to.rect.midX, y: to.rect.minY))
        }
        return (CGPoint(x: from.rect.midX, y: from.rect.midY), CGPoint(x: to.rect.midX, y: to.rect.midY))
    }

    private static func bind(_ ref: BoardBoundRef, on elementID: String, elements: inout [BoardElement]) {
        guard let index = elements.firstIndex(where: { $0.id == elementID }) else { return }
        var refs = elements[index].boundElements
        refs.append(ref)
        elements[index].boundElements = refs
    }

    private static func occupiedRects(in elements: [BoardElement]) -> [CGRect] {
        elements.filter { !$0.isDeleted }.map { BoardGeometry.bounds(of: $0) }
    }

    private static func translated(_ elements: [BoardElement], dx: Double, dy: Double) -> [BoardElement] {
        elements.map { element in
            var moved = element
            moved.x += dx
            moved.y += dy
            return moved
        }
    }
}
