import OrionAppCore
import SwiftUI

extension Bloom.Expression {
    init(_ state: WalyState) {
        switch state {
        case .resting, .summoned: self = .idle
        case .listening: self = .listening
        case .pointing: self = .pointing
        case .thinking: self = .thinking
        case .working: self = .working
        case .needsYou: self = .asking
        case .didntCatch: self = .error
        case .done: self = .done
        }
    }
}

struct WalyFigure: View {
    let expression: Bloom.Expression
    static let side: CGFloat = 40

    var body: some View {
        Bloom(expression: expression)
            .frame(width: Self.side, height: Self.side)
            .allowsHitTesting(false)
    }

    /// Center Bloom just above the upper-right corner, independently of
    /// how much room the transcript or action controls need.
    static func origin(at anchor: CGPoint, in bounds: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, anchor.x - side / 2), max(0, bounds.width - side)),
                y: min(max(0, anchor.y - side / 2 - 4), max(0, bounds.height - side)))
    }

    static func bubbleX(from origin: CGPoint, width: CGFloat, in bounds: CGSize) -> CGFloat {
        let right = origin.x + side + 4
        return right + width <= bounds.width ? right : max(0, origin.x - width - 4)
    }
}

#if DEBUG
struct BloomPreview: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Grid(horizontalSpacing: 28, verticalSpacing: 24) {
            ForEach(0..<2, id: \.self) { row in
                GridRow {
                    ForEach(Bloom.Expression.allCases.dropFirst(row * 4).prefix(4), id: \.self) { expression in
                        VStack(spacing: 16) {
                            Bloom(expression: expression).frame(width: 84, height: 84)
                            Text(expression.rawValue.capitalized).font(.headline)
                            Text("Save draft")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(scheme == .dark ? .black : .white)
                                .frame(width: 120, height: 40)
                                .background(scheme == .dark ? .white : .black, in: .rect(cornerRadius: 10))
                                .padding(4)
                                .overlay { RoundedRectangle(cornerRadius: 14).stroke(.cyan) }
                                .padding(.top, 24)
                                .overlay(alignment: .topLeading) {
                                    let origin = WalyFigure.origin(at: CGPoint(x: 128, y: 24),
                                                                   in: CGSize(width: 160, height: 80))
                                    WalyFigure(expression: expression).offset(x: origin.x, y: origin.y)
                                }
                        }
                    }
                }
            }
        }
        .padding(36)
        .padding(.trailing, 16)
        .background(scheme == .dark ? Color(white: 0.11) : Color(white: 0.98))
    }
}

#Preview("Bloom · cursor companion") { BloomPreview() }
#endif
