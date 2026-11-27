import CoreGraphics
import SwiftUI

/// Phosphor drawn onto a coarse grid and kept as hard squares, so the
/// icons match Orion's pixel art. Rasterised once per icon and cached.
public enum PixelIcon {
    @MainActor private static var cache: [String: [Bool]] = [:]

    /// Row-major, top row first. A pixel is lit when the antialiased coverage passes ~43%.
    @MainActor
    public static func pixels(_ icon: OrionIcon, grid: Int = 16, weight: OrionIcon.Weight = .bold) -> [Bool] {
        let key = "\(icon.rawValue)-\(grid)-\(weight)"
        if let cached = cache[key] { return cached }
        var alpha = [UInt8](repeating: 0, count: grid * grid)
        alpha.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: grid, height: grid, bitsPerComponent: 8,
                                          bytesPerRow: grid, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return }
            let scale = CGFloat(grid) / OrionIcon.gridSize
            // SVG is y-down; flip so memory row 0 is the icon's top row.
            context.translateBy(x: 0, y: CGFloat(grid))
            context.scaleBy(x: scale, y: -scale)
            context.addPath(icon.path(weight).cgPath)
            context.fillPath()
        }
        let lit = alpha.map { $0 > 110 }
        cache[key] = lit
        return lit
    }
}

/// A pixel icon at 16 × `scale` points, filled with the foreground style.
public struct PixelIconView: View {
    private let icon: OrionIcon
    private let scale: Int
    private let weight: OrionIcon.Weight

    public init(_ icon: OrionIcon, scale: Int = 1, weight: OrionIcon.Weight = .bold) {
        self.icon = icon
        self.scale = max(1, min(scale, 3))
        self.weight = weight
    }

    public var body: some View {
        let lit = PixelIcon.pixels(icon, weight: weight)
        let side = CGFloat(16 * scale)
        Canvas { context, _ in
            var path = Path()
            for index in lit.indices where lit[index] {
                path.addRect(CGRect(x: CGFloat(index % 16 * scale), y: CGFloat(index / 16 * scale),
                                    width: CGFloat(scale), height: CGFloat(scale)))
            }
            context.fill(path, with: .foreground)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}
