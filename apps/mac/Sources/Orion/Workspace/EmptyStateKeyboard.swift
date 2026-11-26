import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// A drawn Mac keyboard that lights one key at a time (⌥, D, C, O, T) with a
/// line above explaining it. Holds still on ⌥ under Reduce Motion.
struct EmptyStateKeyboard: View {
    var onStep: (EmptyStateTour.Step) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var start = Date()

    private static let rows: [[(String, CGFloat)]] = [
        [("`", 1)] + "1234567890".map { (String($0), 1) } + [("-", 1), ("=", 1), ("⌫", 1.5)],
        [("⇥", 1.5)] + "QWERTYUIOP".map { (String($0), 1) } + [("[", 1), ("]", 1), ("\\", 1)],
        [("⇪", 1.8)] + "ASDFGHJKL".map { (String($0), 1) } + [(";", 1), ("'", 1), ("↩", 1.8)],
        [("⇧", 2.3)] + "ZXCVBNM".map { (String($0), 1) } + [(",", 1), (".", 1), ("/", 1), ("⇧", 2.3)],
        [("fn", 1), ("⌃", 1), ("⌥", 1.1), ("⌘", 1.4), (" ", 5.4), ("⌘", 1.4), ("⌥", 1.1), ("◀ ▲▼ ▶", 3)],
    ]

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.25)) { context in
            let step = EmptyStateTour.step(atElapsed: context.date.timeIntervalSince(start), reduceMotion: reduceMotion)
            VStack(spacing: OrionSpacing.md) {
                VStack(spacing: OrionSpacing.xs) {
                    HStack(spacing: OrionSpacing.xs) {
                        Text(step.keyLabel)
                            .font(OrionFont.ui(size: 15, weight: .bold))
                            .foregroundStyle(OrionColor.black.color)
                            .padding(.horizontal, OrionSpacing.xs).padding(.vertical, OrionSpacing.xxs / 2)
                            .background(OrionColor.summerYellow.color, in: RoundedRectangle(cornerRadius: OrionRadius.small))
                        Text(step.title).font(OrionFont.ui(size: 22, weight: .semibold))
                    }
                    Text(step.detail).font(OrionFont.ui(size: 13))
                        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                }
                .id(step.keyID)
                .transition(.opacity)
                .animation(.easeInOut(duration: OrionMotion.standard), value: step.keyID)
                keyboard(lit: step.keyID)
                Text("or **drop a file, a link or a GitHub repo** anywhere")
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            .onChange(of: step.keyID, initial: true) { _, _ in onStep(step) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Press Option to summon Waly. D opens Docs, C Canvas, O Browser, T Terminal. Or drop a file, link or GitHub repo.")
    }

    private func keyboard(lit: String) -> some View {
        VStack(spacing: 5) {
            ForEach(Self.rows.indices, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(Self.rows[row].indices, id: \.self) { index in
                        let (label, width) = Self.rows[row][index]
                        key(label, width: width, lit: isLit(label, row: row, index: index, lit: lit))
                    }
                }
            }
        }
        .padding(OrionSpacing.sm)
        // Keys flex (minWidth 0), so in a narrow window the whole board scales down instead of clipping.
        .frame(maxWidth: 560)
        .background(WorkspaceChrome.surface(in: scheme, tint: 0.14),
                    in: .rect(cornerRadius: WorkspaceChrome.cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: WorkspaceChrome.cornerRadius)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme))
                .allowsHitTesting(false)
        }
    }

    /// Only the left ⌥ lights for "option" (row 4, index 2).
    private func isLit(_ label: String, row: Int, index: Int, lit: String) -> Bool {
        lit == "option" ? (row == 4 && index == 2) : label.lowercased() == lit
    }

    private func key(_ label: String, width: CGFloat, lit: Bool) -> some View {
        Text(label)
            .font(OrionFont.ui(size: 9))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .foregroundStyle(lit ? OrionColor.black.color : OrionColorRole.textSecondary.resolve(in: scheme))
            .background(lit ? OrionColor.summerYellow.color : WorkspaceChrome.surface(in: scheme, tint: 0.23),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(OrionColorRole.border.resolve(in: scheme)))
            .offset(y: lit ? 1 : 0)
            .layoutPriority(Double(width))
            .frame(minWidth: 0, idealWidth: 30 * width, maxWidth: 30 * width)
            .animation(.snappy(duration: OrionMotion.quick), value: lit)
    }
}
