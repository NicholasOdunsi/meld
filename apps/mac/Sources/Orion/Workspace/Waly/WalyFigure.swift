import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The wand in each of Waly's states. Same motion language as the hats:
/// working sways, needs-you hops. Reduce Motion draws it still.
struct WalyFigure: View {
    let state: WalyState
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var appeared = Date.now

    /// The 32×74 wand art at 1.5×, so Waly reads clearly beside its bubble.
    static let size = CGSize(width: 48, height: 111)

    var body: some View {
        if state.isVisible, let wand = WorkspaceArt.image(.wand) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSince(appeared)
                pose(Image(nsImage: wand).resizable().interpolation(.none).scaledToFit(), at: t)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .onChange(of: state, initial: true) { _, _ in appeared = .now }
            .accessibilityElement()
            .accessibilityLabel(Self.label(state))
        }
    }

    @ViewBuilder private func pose(_ wand: some View, at t: TimeInterval) -> some View {
        let blue = OrionColorRole.focus.resolve(in: scheme)
        let still = reduceMotion
        switch state {
        case .resting:
            EmptyView()
        case .summoned:
            let pop = still ? 1 : min(1, 0.6 + t / 0.18 * 0.4)
            wand.scaleEffect(pop, anchor: .bottom).overlay(alignment: .topTrailing) { sparkle(t, color: blue) }
        case .listening, .pointing:
            wand.background(alignment: .topTrailing) { glow(blue, strength: Double(level)) }
        case .thinking:
            wand.rotationEffect(.degrees(still ? 0 : (t / 0.6).truncatingRemainder(dividingBy: 1) * 360))
        case .working:
            walking(wand, at: t)
        case .needsYou:
            let (lift, sx, sy) = still ? (0, 1, 1) : OrionHatMark.hopPose((t / 1.6).truncatingRemainder(dividingBy: 1))
            wand.scaleEffect(x: sx, y: sy, anchor: .bottom).offset(y: -lift)
        case .didntCatch:
            let shake = still || t > 0.45 ? 0 : sin(t * 2 * .pi / 0.15) * 4
            wand.offset(x: shake).opacity(0.5)
        case .done:
            wand.overlay(alignment: .topTrailing) { burst(t, color: blue) }
        }
    }

    private func walking(_ wand: some View, at time: TimeInterval) -> some View {
        let stride = time * 2 * .pi / 1.4
        let lean = reduceMotion ? 0 : sin(stride) * 0.16
        let lift = reduceMotion ? 0 : abs(sin(stride)) * 5
        let sway = OrionHatMark.workingSwayTransform(skewRadians: lean, height: Self.size.height)
        let reflectionHeight = Self.size.height * 0.28
        let gold = Color.orange.mix(with: .yellow, by: 0.65)

        return wand.frame(width: Self.size.width, height: Self.size.height)
            .transformEffect(sway)
            .offset(y: -lift)
            .background(alignment: .bottom) {
                ZStack(alignment: .top) {
                    Ellipse()
                        .fill(gold.opacity(0.26))
                        .frame(width: Self.size.width, height: OrionSpacing.sm)
                        .blur(radius: OrionSpacing.xs)
                    wand.frame(width: Self.size.width, height: Self.size.height)
                        .transformEffect(sway)
                        .scaleEffect(x: 0.85, y: -0.28)
                        .frame(height: reflectionHeight)
                        .mask(LinearGradient(colors: [.white, .white.opacity(0.75), .clear],
                                             startPoint: .top, endPoint: .bottom))
                        .opacity(0.38 - lift * 0.025)
                        .offset(y: lift)
                    if !reduceMotion { footSparks(at: time, color: gold) }
                }
                .frame(height: reflectionHeight)
                .offset(y: reflectionHeight - OrionSpacing.xxs)
                .accessibilityHidden(true)
            }
    }

    private func footSparks(at time: TimeInterval, color: Color) -> some View {
        ZStack {
            ForEach(0..<5) { index in
                let phase = ((max(0, time) + Double(index) * 0.23) / 1.15).truncatingRemainder(dividingBy: 1)
                let direction = index.isMultiple(of: 2) ? -1.0 : 1.0
                Rectangle().fill(color)
                    .frame(width: index.isMultiple(of: 3) ? 3 : 2, height: index.isMultiple(of: 3) ? 3 : 2)
                    .offset(x: direction * (5 + phase * Double(15 + index * 3)), y: 7 - phase * 17)
                    .opacity((1 - phase) * 0.8)
            }
        }
    }

    /// A soft square glow behind the star; brighter as you speak louder.
    private func glow(_ color: Color, strength: Double) -> some View {
        Rectangle()
            .fill(color.opacity(0.25 + 0.6 * min(1, max(0, strength))))
            .frame(width: OrionSpacing.md, height: OrionSpacing.md)
            .blur(radius: 6)
            .offset(x: 2, y: 2)
    }

    /// Four pixels flying out from the star when summoned (first 0.4 s).
    private func sparkle(_ t: TimeInterval, color: Color) -> some View {
        pixels(count: 4, t: t, duration: 0.4, distance: 12, color: color)
    }

    /// Eight pixels in a ring when done (first 0.6 s).
    private func burst(_ t: TimeInterval, color: Color) -> some View {
        pixels(count: 8, t: t, duration: 0.6, distance: 18, color: color)
    }

    private func pixels(count: Int, t: TimeInterval, duration: TimeInterval, distance: CGFloat, color: Color) -> some View {
        let p = reduceMotion ? 1 : min(1, t / duration)
        return ZStack {
            ForEach(0..<count, id: \.self) { index in
                let angle = Double(index) / Double(count) * 2 * .pi
                Rectangle().fill(color)
                    .frame(width: 3, height: 3)
                    .offset(x: cos(angle) * distance * p, y: sin(angle) * distance * p)
                    .opacity(reduceMotion ? 0 : 1 - p)
            }
        }
        .frame(width: OrionSpacing.md, height: OrionSpacing.md)
        .allowsHitTesting(false)
    }

    static func label(_ state: WalyState) -> String {
        switch state {
        case .resting: ""
        case .summoned, .listening: "Waly is listening"
        case .pointing: "Waly sees what you're circling"
        case .thinking: "Waly is thinking"
        case .working: "Waly is working"
        case .needsYou: "Waly needs you"
        case .didntCatch: "Waly didn't catch that"
        case .done: "Waly is done"
        }
    }
}

#Preview("Waly states") {
    HStack(spacing: OrionSpacing.lg) {
        ForEach(WalyState.allCases.filter(\.isVisible), id: \.self) { state in
            VStack { WalyFigure(state: state, level: 0.6); Text(state.rawValue).font(.caption) }
        }
    }
    .padding(OrionSpacing.xl)
}
