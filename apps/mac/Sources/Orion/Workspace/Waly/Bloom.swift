import OrionDesignSystem
import SwiftUI

/// Bloom study (738563eb). Coordinates are in a 100-unit square centered at
/// the origin. Only the features change pose. Small faces use the mini weights.
struct Bloom: View {
    enum Expression: String, CaseIterable {
        case idle, listening, thinking, working, pointing, done, asking, error

        /// Hold the most legible keyframe, including the closed phase of the wink.
        var peakTime: TimeInterval {
            switch self {
            case .idle: 5 * 0.25
            case .listening: 1.4 * 0.3
            case .thinking: 2.6 * 0.45
            case .working: 1.6 * 0.79
            case .pointing: 1.8 * 0.25
            case .done: 2.8 * 0.4
            case .asking: 2.4 * 0.3
            case .error: 3 * 0.4
            }
        }

        var label: String {
            switch self {
            case .idle: "Waly"
            case .listening: "Waly is listening"
            case .thinking: "Waly is thinking"
            case .working: "Waly is working"
            case .pointing: "Waly sees what you're circling"
            case .done: "Waly is done"
            case .asking: "Waly has a question"
            case .error: "Waly encountered a problem"
            }
        }
    }

    let expression: Expression
    var paused = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still || paused)) { tick in
            Canvas { context, size in
                let side = min(size.width, size.height)
                context.translateBy(x: size.width / 2, y: size.height / 2)
                context.scaleBy(x: side / 100, y: side / 100)
                shell(&context)
                let time = still || paused ? expression.peakTime : max(0, tick.date.timeIntervalSince(start))
                features(&context, pose: Pose(expression, time: time), mini: side <= 56)
            }
        }
        .onChange(of: expression) { start = .now }
        .accessibilityElement()
        .accessibilityLabel(expression.label)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func shell(_ context: inout GraphicsContext) {
        let outline = Path { p in
            p.move(to: CGPoint(x: -18, y: -31))
            func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
                p.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: c, y: d))
            }
            curve(-14, -54, 14, -54, 18, -31)
            curve(41, -40, 55, -15, 36, 0)
            curve(55, 15, 41, 40, 18, 31)
            curve(14, 54, -14, 54, -18, 31)
            curve(-41, 40, -55, 15, -36, 0)
            curve(-55, -15, -41, -40, -18, -31)
            p.closeSubpath()
        }
        let accent = OrionColor.dayBreakBlue.color
        let focus = OrionColor.electricBlue.color
        let mist = Color.white.mix(with: accent, by: 0.55)
        let dew = Gradient(stops: [
            .init(color: .white, location: 0),
            .init(color: .white.mix(with: accent, by: 0.12), location: 0.38),
            .init(color: mist, location: 0.74),
            .init(color: mist.mix(with: focus, by: 0.44), location: 0.94),
            .init(color: .white.mix(with: focus, by: 0.25), location: 1),
        ])
        context.fill(outline, with: .radialGradient(dew, center: CGPoint(x: -15, y: -33), startRadius: 0, endRadius: 85))
        let rim = Gradient(colors: [.white, accent.opacity(0.14), focus.opacity(scheme == .dark ? 0.32 : 0.5)])
        context.stroke(outline, with: .linearGradient(rim, startPoint: CGPoint(x: -45, y: -48),
                                                     endPoint: CGPoint(x: 18, y: 48)), lineWidth: 1.5)
    }

    private func features(_ context: inout GraphicsContext, pose: Pose, mini: Bool) {
        let ink = GraphicsContext.Shading.color(OrionColor.black.color)
        let rose = OrionColor.candyPink.color.mix(with: OrionColor.loudRed.color, by: 0.28)
        context.translateBy(x: pose.x, y: pose.y)
        context.rotate(by: .degrees(pose.tilt))
        func arc(_ x: Double, _ y: Double, _ cx: Double, _ cy: Double, _ ex: Double, _ ey: Double) -> Path {
            Path { p in
                p.move(to: CGPoint(x: x, y: y))
                p.addQuadCurve(to: CGPoint(x: ex, y: ey), control: CGPoint(x: cx, y: cy))
            }
        }
        for side in [-1.0, 1.0] {
            var cheek = context
            cheek.translateBy(x: side * 20, y: 7)
            cheek.scaleBy(x: 1, y: 5/8)
            cheek.opacity = expression == .done ? 0.66 + 0.34 * pose.flush : 0.19
            let blush = Gradient(colors: [rose.opacity(0.86), rose.opacity(0)])
            cheek.fill(Path(ellipseIn: CGRect(x: -9, y: -9, width: 18, height: 18)),
                       with: .radialGradient(blush, center: .zero, startRadius: 0, endRadius: 8 + 0.64 * pose.flush))
            var eye = context
            eye.translateBy(x: side * 13 + pose.gaze, y: pose.lift + (expression == .asking ? -side * 2 : 0))
            eye.scaleBy(x: 1, y: pose.squint)
            if expression == .done {
                eye.stroke(arc(-5, 1, 0, -6, 5, 1), with: ink, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            } else {
                let r = mini ? 4.3 : 3.6
                let h = (mini ? 5.7 : 5.1) * (side > 0 ? pose.right : pose.left)
                eye.fill(Path(roundedRect: CGRect(x: -r, y: -h, width: 2*r, height: 2*h),
                              cornerSize: CGSize(width: r, height: min(r, h))), with: ink)
            }
        }
        let brow = StrokeStyle(lineWidth: 2.2, lineCap: .round)
        if expression == .asking {
            let y = -12 - pose.raise
            context.stroke(arc(9, y, 13, y - 3, 17, y), with: ink, style: brow)
        } else if expression == .error {
            context.stroke(arc(-17, -7, -13, -9, -10, -10), with: ink, style: brow)
            context.stroke(arc(10, -10, 13, -9, 17, -7), with: ink, style: brow)
        }

        let mouth: Path = switch expression {
        case .idle: arc(-4, 8, 0, 13, 4, 8)
        case .listening: Path(ellipseIn: CGRect(x: -2, y: 5.6, width: 4, height: 4.8))
        case .thinking: arc(-3, 8, 0, 8, 3, 8)
        case .working: arc(-3, 7, 0, 9, 3, 7)
        case .pointing: arc(-5, 7, -1, 12, 5, 6)
        case .done: arc(-6, 6, 0, 16, 6, 6)
        case .asking: arc(-2, 9, 1, 7, 4, 9)
        case .error: arc(-5, 11, 0, 5, 5, 11)
        }
        context.translateBy(x: pose.purse, y: 8)
        context.scaleBy(x: pose.width, y: pose.height)
        context.translateBy(x: 0, y: -8)
        context.stroke(mouth, with: ink, style: StrokeStyle(lineWidth: mini ? 3.5 : 2.6, lineCap: .round))
    }

    /// Keyframes are fractions of one cycle, as in the web study.
    struct Pose {
        var x = 0.0, y = 0.0, tilt = 0.0, flush = 0.0, raise = 0.0
        var gaze = 0.0, lift = 0.0, squint = 1.0, left = 1.0, right = 1.0
        var purse = 0.0, width = 1.0, height = 1.0

        init(_ expression: Expression, time: Double) {
            func key(_ seconds: Double, _ points: (Double, Double)...) -> Double {
                let phase = (time / seconds).truncatingRemainder(dividingBy: 1)
                var previous = (0.0, 0.0)
                for next in points + [(1, 0)] {
                    if phase < next.0 {
                        let u = (phase - previous.0) / (next.0 - previous.0)
                        return previous.1 + (next.1 - previous.1) * u*u*(3 - 2*u)
                    }
                    previous = next
                }
                return 0
            }
            switch expression {
            case .idle:
                x = key(5, (0.25, -2.6), (0.52, -2.6))
                squint -= key(3.7, (0.35, 0), (0.38, 0.87), (0.41, 0))
            case .listening:
                x = -1
                y = -1
                left = 1.18 * (1 + key(1.4, (0.3, 0.24), (0.5, -0.04), (0.7, 0.24)))
                right = left
                let part = key(1.4, (0.5, 1))
                width -= 0.15 * part
                height -= 0.45 * part
            case .thinking:
                x = 1
                y = -3
                gaze = key(2.6, (0, -4), (0.15, -4), (0.31, 3), (0.62, 3), (0.71, 0), (1, -4))
                lift = key(2.6, (0, -1.8), (0.62, -1.8), (0.71, 0), (1, -1.8))
                squint = 0.9 - key(2.6, (0.62, 0), (0.71, 0.76))
                let focus = key(2.6, (0.35, 1), (0.7, 1))
                purse = 2.52 * focus
                width -= 0.32 * focus
            case .working:
                x = -3
                y = 3
                left = 0.76
                right = left
                gaze = -3.4 + key(1.6, (0.79, 8.9), (0.95, 0))
                width -= key(1.6, (0.75, 0.32))
            case .pointing, .done:
                let grin = key(expression == .done ? 2.8 : 1.8, (0.4, 1))
                width += 0.22 * grin
                height += 0.35 * grin
                if expression == .pointing {
                    x = -3
                    y = 2
                    right = 0.22 + key(1.8, (0.25, 0), (0.38, 0.77), (0.88, 0.77), (0.96, 0))
                } else {
                    flush = key(2.8, (0.5, 1))
                    lift = -grin
                    squint -= 0.2 * grin
                }
            case .asking:
                x = 1
                left = 0.79
                right = 1.1
                let ask = key(2.4, (0.3, 1), (0.65, 1))
                tilt = -9 * ask
                raise = 1.8 * ask
            case .error:
                y = 1
                left = 0.57
                right = left
                let lower = key(3, (0.4, 1), (0.65, 1))
                squint -= 0.3 * lower
                lift = 2.9 * lower
                purse = key(3, (0.08, 1.2), (0.16, -1.2), (0.24, 1.2), (0.32, -1.2), (0.4, 0))
            }
        }
    }
}
