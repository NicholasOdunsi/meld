import AppKit
import OrionAppCore
import SwiftUI

/// Board text uses the system font (monospaced for Excalidraw's code fonts 3 and 8), so drawing
/// and measuring always agree.
enum BoardTextLayout {
    static func isMonospaced(_ family: Int) -> Bool { family == 3 || family == 8 }

    static func font(size: Double, family: Int) -> NSFont {
        isMonospaced(family) ? .monospacedSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
    }

    static func swiftUIFont(size: Double, family: Int) -> Font {
        .system(size: size, design: isMonospaced(family) ? .monospaced : .default)
    }

    /// The measured size of a text element at its current font size, family and line height.
    static func size(of element: BoardElement) -> CGSize {
        size(of: element.text, fontSize: element.fontSize, family: element.fontFamily, lineHeight: element.lineHeight)
    }

    static func size(of text: String, fontSize: Double, family: Int, lineHeight: Double) -> CGSize {
        let font = font(size: fontSize, family: family)
        let lines = text.components(separatedBy: "\n")
        let width = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return CGSize(width: ceil(max(width, fontSize / 2)), height: ceil(Double(lines.count) * fontSize * lineHeight))
    }
}
