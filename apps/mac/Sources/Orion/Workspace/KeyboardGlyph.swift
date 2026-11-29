import OrionDesignSystem
import SwiftUI

/// Draws the keyboard's Latin letters and digits as 5×7 bitmap glyphs.
struct KeyboardGlyph: View {
    let label: String

    var body: some View {
        if let rows = Self.glyphs[label] {
            Canvas { context, _ in
                let pixel = 1.7
                let step = 2.15
                var path = Path()
                for (row, mask) in rows.enumerated() {
                    for column in 0..<5 where mask & (1 << (4 - column)) != 0 {
                        path.addRect(CGRect(x: Double(column) * step, y: Double(row) * step, width: pixel, height: pixel))
                    }
                }
                context.fill(path, with: .foreground)
            }
            .frame(width: 4 * 2.15 + 1.7, height: 6 * 2.15 + 1.7)
        } else {
            Text(label)
                .font(OrionFont.ui(size: label == "⌥" ? 16 : 12, weight: .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    // Each row packs its five pixels into the low bits, leftmost pixel first.
    private static let glyphs: [String: [UInt8]] = [
        "A": [14, 17, 17, 31, 17, 17, 17], "B": [30, 17, 17, 30, 17, 17, 30],
        "C": [14, 17, 16, 16, 16, 17, 14], "D": [30, 17, 17, 17, 17, 17, 30],
        "E": [31, 16, 16, 30, 16, 16, 31], "F": [31, 16, 16, 30, 16, 16, 16],
        "G": [14, 17, 16, 23, 17, 17, 15], "H": [17, 17, 17, 31, 17, 17, 17],
        "I": [31, 4, 4, 4, 4, 4, 31], "J": [7, 2, 2, 2, 18, 18, 12],
        "K": [17, 18, 20, 24, 20, 18, 17], "L": [16, 16, 16, 16, 16, 16, 31],
        "M": [17, 27, 21, 21, 17, 17, 17], "N": [17, 25, 21, 19, 17, 17, 17],
        "O": [14, 17, 17, 17, 17, 17, 14], "P": [30, 17, 17, 30, 16, 16, 16],
        "Q": [14, 17, 17, 17, 21, 18, 13], "R": [30, 17, 17, 30, 20, 18, 17],
        "S": [15, 16, 16, 14, 1, 1, 30], "T": [31, 4, 4, 4, 4, 4, 4],
        "U": [17, 17, 17, 17, 17, 17, 14], "V": [17, 17, 17, 17, 17, 10, 4],
        "W": [17, 17, 17, 21, 21, 27, 17], "X": [17, 17, 10, 4, 10, 17, 17],
        "Y": [17, 17, 10, 4, 4, 4, 4], "Z": [31, 1, 2, 4, 8, 16, 31],
        "0": [14, 17, 19, 21, 25, 17, 14], "1": [4, 12, 4, 4, 4, 4, 14],
        "2": [14, 17, 1, 2, 4, 8, 31], "3": [30, 1, 1, 14, 1, 1, 30],
        "4": [2, 6, 10, 18, 31, 2, 2], "5": [31, 16, 16, 30, 1, 1, 30],
        "6": [14, 16, 16, 30, 17, 17, 14], "7": [31, 1, 2, 4, 8, 8, 8],
        "8": [14, 17, 17, 14, 17, 17, 14], "9": [14, 17, 17, 15, 1, 1, 14],
    ]
}
