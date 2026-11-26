import CoreGraphics

/// Rectangles for 1–4 panes inside `size`, top-left origin.
public enum PaneLayout {
    public static let maxPanes = 4

    public static func frames(count: Int, in size: CGSize, gap: CGFloat) -> [CGRect] {
        let n = min(max(count, 0), maxPanes)
        let halfW = (size.width - gap) / 2
        let halfH = (size.height - gap) / 2
        let right = halfW + gap
        let lower = halfH + gap
        switch n {
        case 0: return []
        case 1: return [CGRect(origin: .zero, size: size)]
        case 2: return [CGRect(x: 0, y: 0, width: halfW, height: size.height),
                        CGRect(x: right, y: 0, width: halfW, height: size.height)]
        case 3: return [CGRect(x: 0, y: 0, width: halfW, height: size.height),
                        CGRect(x: right, y: 0, width: halfW, height: halfH),
                        CGRect(x: right, y: lower, width: halfW, height: halfH)]
        default: return [CGRect(x: 0, y: 0, width: halfW, height: halfH),
                         CGRect(x: right, y: 0, width: halfW, height: halfH),
                         CGRect(x: 0, y: lower, width: halfW, height: halfH),
                         CGRect(x: right, y: lower, width: halfW, height: halfH)]
        }
    }
}
