import Foundation

public struct BoardRGBA: Equatable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(r: Double, g: Double, b: Double, a: Double) { self.r = r; self.g = g; self.b = b; self.a = a }
}

public enum BoardColor {
    /// "#rgb", "#rrggbb" or "#rrggbbaa". "transparent" and anything else give nil (draw nothing).
    public static func parse(_ text: String) -> BoardRGBA? {
        guard text.hasPrefix("#") else { return nil }
        var hex = String(text.dropFirst())
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else { return nil }
        let hasAlpha = hex.count == 8
        let r = Double((value >> (hasAlpha ? 24 : 16)) & 0xff) / 255
        let g = Double((value >> (hasAlpha ? 16 : 8)) & 0xff) / 255
        let b = Double((value >> (hasAlpha ? 8 : 0)) & 0xff) / 255
        let a = hasAlpha ? Double(value & 0xff) / 255 : 1
        return BoardRGBA(r: r, g: g, b: b, a: a)
    }

    /// In dark mode, near-black ink is drawn off-white so it stays readable. Other colours are unchanged.
    public static func adapted(_ colour: BoardRGBA, dark: Bool) -> BoardRGBA {
        guard dark else { return colour }
        let luminance = 0.2126 * colour.r + 0.7152 * colour.g + 0.0722 * colour.b
        // Pure red's luminance is 0.2126, so a 0.25 cutoff would repaint it. Stay under that.
        return luminance < 0.2 ? BoardRGBA(r: 0.976, g: 0.976, b: 0.976, a: colour.a) : colour
    }
}
