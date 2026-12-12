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

    /// The colour the board draws for a stored colour. In dark mode this is Excalidraw 0.18's dark theme,
    /// the CSS filter `invert(93%) hue-rotate(180deg)` the website draws the same board through, worked in
    /// sRGB as browsers do: `clamp(0.93 − 0.86 · H · c)`, where H is the hue-rotate(180°) matrix.
    /// So stored black is drawn light grey, white is drawn as the dark board, and colours keep their hue.
    /// Alpha is unchanged. In light mode nothing changes.
    public static func adapted(_ colour: BoardRGBA, dark: Bool) -> BoardRGBA {
        guard dark else { return colour }
        let drawn = unclampedDark(colour)
        return BoardRGBA(r: unit(drawn.r), g: unit(drawn.g), b: unit(drawn.b), a: colour.a)
    }

    /// The stored colour the board draws as `shown`: the exact inverse of `adapted`.
    /// The dark filter squeezes colours into a narrower range (pure white is out of reach), so the inverse
    /// is clamped channel by channel to the nearest storable value. That keeps greys grey: white stores
    /// black, which is drawn #ededed, and asking again for #ededed gives black again. Alpha is kept.
    public static func unadapted(_ shown: BoardRGBA, dark: Bool) -> BoardRGBA {
        guard dark else { return shown }
        // H is its own inverse and its rows sum to 1, so c = (0.93 − H · shown) / 0.86.
        let rotated = hueRotate180(shown)
        return BoardRGBA(r: unit((invertAmount - rotated.r) / invertScale), g: unit((invertAmount - rotated.g) / invertScale),
                         b: unit((invertAmount - rotated.b) / invertScale), a: shown.a)
    }

    // MARK: Excalidraw's dark filter

    /// invert(93%): c ↦ 0.93 − 0.86 c.
    private static let invertAmount = 0.93
    private static let invertScale = 1 - 2 * (1 - invertAmount)

    /// The CSS hue-rotate matrix at 180° (cos −1, sin 0), from the Filter Effects spec.
    private static func hueRotate180(_ c: BoardRGBA) -> BoardRGBA {
        BoardRGBA(r: -0.574 * c.r + 1.430 * c.g + 0.144 * c.b,
                  g: 0.426 * c.r + 0.430 * c.g + 0.144 * c.b,
                  b: 0.426 * c.r + 1.430 * c.g - 0.856 * c.b,
                  a: c.a)
    }

    /// hue-rotate(180°) after invert(93%), before the final clamp.
    private static func unclampedDark(_ c: BoardRGBA) -> BoardRGBA {
        let rotated = hueRotate180(c)
        return BoardRGBA(r: invertAmount - invertScale * rotated.r, g: invertAmount - invertScale * rotated.g,
                         b: invertAmount - invertScale * rotated.b, a: c.a)
    }

    private static func unit(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }
}
