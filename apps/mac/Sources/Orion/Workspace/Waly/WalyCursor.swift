import AppKit
import SwiftUI

/// Keep the arrow's precise hot spot. The animated companion lives in the
/// workspace overlay so it can change expression without replacing NSCursor.
struct WalyCursor: View {
    let expression: Bloom.Expression
    let pointer: CGPoint
    let bounds: CGSize

    var body: some View {
        let side = WalyFigure.side
        WalyFigure(expression: expression)
            .offset(x: pointer.x + side + 8 > bounds.width ? pointer.x - side : pointer.x + 8,
                    y: pointer.y < side ? pointer.y : pointer.y - side)
    }

    private(set) static var isPushed = false

    static func push() {
        guard !isPushed else { return }
        NSCursor.arrow.push()
        isPushed = true
    }

    static func pop() {
        guard isPushed else { return }
        NSCursor.pop()
        isPushed = false
    }

    static func reassert() {
        if isPushed { NSCursor.arrow.set() }
    }
}
