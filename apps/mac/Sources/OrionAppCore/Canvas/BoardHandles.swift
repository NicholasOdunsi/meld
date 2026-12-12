import CoreGraphics

public enum BoardHandle: String, CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    /// Which way the pointer should show this edge can be dragged.
    public var resizeAxis: BoardResizeAxis {
        switch self {
        case .left, .right: .horizontal
        case .top, .bottom: .vertical
        case .topLeft, .bottomRight: .diagonalDown
        case .topRight, .bottomLeft: .diagonalUp
        }
    }
}

public enum BoardResizeAxis: Sendable, Equatable {
    case horizontal, vertical, diagonalDown, diagonalUp
}

public enum BoardHandles {
    public static func position(_ handle: BoardHandle, of rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        }
    }

    public static func hit(_ point: CGPoint, rect: CGRect, radius: Double) -> BoardHandle? {
        BoardHandle.allCases.first { handle in
            let p = position(handle, of: rect)
            return abs(Double(p.x - point.x)) <= radius && abs(Double(p.y - point.y)) <= radius
        }
    }

    /// `original` with the grabbed edges moved to `point`. ⇧ (keepAspect) keeps the shape on corner handles.
    public static func resized(_ original: CGRect, handle: BoardHandle, to point: CGPoint, keepAspect: Bool) -> CGRect {
        var minX = Double(original.minX), maxX = Double(original.maxX)
        var minY = Double(original.minY), maxY = Double(original.maxY)
        let px = Double(point.x), py = Double(point.y)
        switch handle {
        case .topLeft: minX = px; minY = py
        case .top: minY = py
        case .topRight: maxX = px; minY = py
        case .right: maxX = px
        case .bottomRight: maxX = px; maxY = py
        case .bottom: maxY = py
        case .bottomLeft: minX = px; maxY = py
        case .left: minX = px
        }
        var rect = CGRect(x: min(minX, maxX), y: min(minY, maxY), width: max(abs(maxX - minX), 1), height: max(abs(maxY - minY), 1))
        let corner: Set<BoardHandle> = [.topLeft, .topRight, .bottomLeft, .bottomRight]
        if keepAspect, corner.contains(handle), original.width > 0, original.height > 0 {
            let scale = max(Double(rect.width / original.width), Double(rect.height / original.height))
            let width = Double(original.width) * scale, height = Double(original.height) * scale
            let anchor = position(opposite(handle), of: original)
            let x = handle == .topLeft || handle == .bottomLeft ? Double(anchor.x) - width : Double(anchor.x)
            let y = handle == .topLeft || handle == .topRight ? Double(anchor.y) - height : Double(anchor.y)
            rect = CGRect(x: x, y: y, width: width, height: height)
        }
        return rect
    }

    private static func opposite(_ handle: BoardHandle) -> BoardHandle {
        switch handle {
        case .topLeft: .bottomRight
        case .top: .bottom
        case .topRight: .bottomLeft
        case .right: .left
        case .bottomRight: .topLeft
        case .bottom: .top
        case .bottomLeft: .topRight
        case .left: .right
        }
    }
}
