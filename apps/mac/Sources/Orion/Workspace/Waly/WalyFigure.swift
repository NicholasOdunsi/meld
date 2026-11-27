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

    var body: some View {
        if state.isVisible, let wand = WorkspaceArt.image(.wand) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSince(appeared)
                pose(Image(nsImage: wand).resizable().interpolation(.none).scaledToFit(), at: t)
            }
            .frame(width: OrionSpacing.lg, height: OrionSpacing.xxl)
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
            let phase = still ? 0.25 : (t / 2.8).truncatingRemainder(dividingBy: 1)
            let skew = still ? 0 : (5 - 11 * (0.5 - 0.5 * cos(phase * 2 * .pi))) * .pi / 180
            GeometryReader { geo in
                wand.frame(width: geo.size.width, height: geo.size.height)
                    .transformEffect(OrionHatMark.workingSwayTransform(skewRadians: skew, height: geo.size.height))
            }
            .background(alignment: .topTrailing) { glow(blue, strength: 0.35) }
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
