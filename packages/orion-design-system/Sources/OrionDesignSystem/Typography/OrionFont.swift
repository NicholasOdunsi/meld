import CoreText
import SwiftUI

public enum OrionFont {
    @MainActor
    public static func font(for style: OrionTextStyle, size: CGFloat, emphasized: Bool = false) -> Font {
        let weight: Font.Weight = style.isBold || emphasized ? .bold : .regular
        let resource = style.isHeadline ? "SpaceGrotesk-Bold" : (style.isBold || emphasized ? "Manrope-Bold" : "Manrope-Regular")
        return resolvedFont(name: FontRegistration.names[resource], size: size, weight: weight)
    }

    static func resolvedFont(name: String?, size: CGFloat, weight: Font.Weight) -> Font {
        guard let name else {
            return .system(size: size, weight: weight, design: .default)
        }
        return .custom(name, fixedSize: size).weight(weight)
    }
}

public enum OrionUIWeight: Sendable { case regular, semibold, bold }

public extension OrionFont {
    /// The workspace font: Segoe UI when the Mac has it, otherwise bundled Selawik
    /// (Microsoft's open-licence match). Segoe UI itself is never bundled.
    @MainActor
    static func ui(size: CGFloat, weight: OrionUIWeight = .regular) -> Font {
        let (segoe, selawik, fallback): (String, String, Font.Weight) = switch weight {
        case .regular: ("SegoeUI", "Selawik-Regular", .regular)
        case .semibold: ("SegoeUI-Semibold", "Selawik-Semibold", .semibold)
        case .bold: ("SegoeUI-Bold", "Selawik-Bold", .bold)
        }
        if isInstalled(segoe) { return .custom(segoe, fixedSize: size) }
        return resolvedFont(name: FontRegistration.names[selawik], size: size, weight: fallback)
    }

    @MainActor private static var installed: [String: Bool] = [:]

    @MainActor
    private static func isInstalled(_ postScriptName: String) -> Bool {
        if let known = installed[postScriptName] { return known }
        let font = CTFontCreateWithName(postScriptName as CFString, 12, nil)
        let found = CTFontCopyPostScriptName(font) as String == postScriptName
        installed[postScriptName] = found
        return found
    }
}
