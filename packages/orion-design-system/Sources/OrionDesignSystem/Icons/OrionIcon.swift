import SwiftUI

/// Orion's icon set: Phosphor (https://phosphoricons.com, MIT), compiled into
/// native SwiftUI shapes. Use `OrionIconView` to draw one.
///
/// To add an icon, see `scripts/generate-phosphor-icons.mjs`.
public enum OrionIcon: String, CaseIterable, Sendable {
    case house, lightbulb, sparkle, plus, paintBrush, gearSix, sidebar, caretDown
    case dotsThree, pencil, trash, x, chatCircle
    case folder, rocketLaunch, target, flag, star, heart, briefcase, chartBar, calendar
    case bookmark, trophy, shield, compass, puzzlePiece, megaphone, gift, camera, palette
    case globe, bank, coins, creditCard, wallet, crown, graduationCap, chartLineUp
    case receipt, storefront, plant
    case fileArrowUp, microphone, magnifyingGlass, arrowClockwise, caretLeft, caretRight, link
    case githubLogo, lock, arrowUp, speakerHigh, speakerSlash, question, check, warning
    case cursor, hand, frameCorners, square, circle, triangle, diamond, lineSegment, arrowUpRight, textT, image, code, eraser, shapes
    case minus, magnifyingGlassPlus, magnifyingGlassMinus, copy, arrowLineUp, arrowLineDown
    case dropHalf, textAlignLeft, textAlignCenter, textAlignRight
    case arrowUUpLeft, arrowUUpRight, arrowsOutLineHorizontal, arrowsOutLineVertical, arrowsInLineHorizontal, boundingBox
    case paperPlaneRight, play, stop
    /// Orion's own glyphs, drawn in Phosphor's style (see `ORION_GLYPHS` in the generator).
    case cornerRadius, strokeWeight

    /// Phosphor weights Orion uses: regular for resting, fill for selected, bold for emphasis.
    public enum Weight: Sendable { case regular, fill, bold }

    /// Shapes are parsed once and reused.
    @MainActor private static var cache: [String: Path] = [:]

    @MainActor
    func path(_ weight: Weight) -> Path {
        let key = "\(rawValue)-\(weight)"
        if let cached = Self.cache[key] { return cached }
        let table = switch weight {
        case .regular: PhosphorPaths.regular
        case .fill: PhosphorPaths.fill
        case .bold: PhosphorPaths.bold
        }
        let data = table[self] ?? ""
        let path = SVGPathParser.path(data)
        Self.cache[key] = path
        return path
    }

    /// Phosphor draws on a 256×256 grid.
    static let gridSize: Double = 256
}

/// One Orion icon, filled with the current foreground style (so it follows
/// tint, selection and light/dark mode like a system symbol). Sizes with text.
public struct OrionIconView: View {
    private let icon: OrionIcon
    private let weight: OrionIcon.Weight
    @ScaledMetric(relativeTo: .body) private var size: Double = 16

    public init(_ icon: OrionIcon, weight: OrionIcon.Weight = .regular) {
        self.icon = icon
        self.weight = weight
    }

    public var body: some View {
        OrionIconShape(path: icon.path(weight))
            .fill(.foreground)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

private struct OrionIconShape: Shape {
    let path: Path

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / OrionIcon.gridSize
        return path.applying(
            CGAffineTransform(scaleX: scale, y: scale)
                .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
        )
    }
}
