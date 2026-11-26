import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// A quiet keyboard with live keycaps for the workspace shortcuts.
struct EmptyStateKeyboard: View {
    let summon: () -> Void
    let openTool: (WorkspaceTool) -> Void
    let summonID: UUID?
    let message: WalyMessage?
    @Environment(\.colorScheme) private var scheme

    private static let keyHeight = OrionSpacing.xl
    private static let gap = OrionSpacing.xxs
    private static let rows: [[(String, CGFloat)]] = [
        [("`", 1)] + "1234567890".map { (String($0), 1) } + [("-", 1), ("=", 1), ("⌫", 1.55)],
        [("⇥", 1.55)] + "QWERTYUIOP".map { (String($0), 1) } + [("[", 1), ("]", 1), ("\\", 1)],
        [("⇪", 1.85)] + "ASDFGHJKL".map { (String($0), 1) } + [(";", 1), ("'", 1), ("↩", 1.7)],
        [("⇧", 2.35)] + "ZXCVBNM".map { (String($0), 1) } + [(",", 1), (".", 1), ("/", 1), ("⇧", 2.2)],
        [("fn", 1), ("⌃", 1), ("⌥", 1.1), ("⌘", 1.25), (" ", 5.3), ("⌘", 1.25), ("⌥", 1.1), ("◀ ▲▼ ▶", 2.55)],
    ]

    var body: some View {
        VStack(spacing: OrionSpacing.md) {
            VStack(spacing: OrionSpacing.xxs) {
                Text("Summon Waly")
                    .font(OrionFont.ui(size: 22, weight: .semibold))
                Text("Click ⌥ on the keyboard")
                    .font(OrionFont.ui(size: 13))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            keyboard
            Text("Or drop a file, link, or GitHub repo anywhere")
                .font(OrionFont.ui(size: 12))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
        }
    }

    private var keyboard: some View {
        GeometryReader { geometry in
            VStack(spacing: Self.gap) {
                ForEach(Self.rows.indices, id: \.self) { row in
                    let keys = Self.rows[row]
                    let units = keys.reduce(0) { $0 + $1.1 }
                    let available = max(0, geometry.size.width - CGFloat(keys.count - 1) * Self.gap)
                    HStack(spacing: Self.gap) {
                        ForEach(keys.indices, id: \.self) { index in
                            let (label, width) = keys[index]
                            key(label, isSummon: row == 4 && index == 2)
                                .frame(width: available * width / units, height: Self.keyHeight)
                        }
                    }
                }
            }
        }
        .frame(height: CGFloat(Self.rows.count) * Self.keyHeight + CGFloat(Self.rows.count - 1) * Self.gap)
        .padding(OrionSpacing.sm)
        .frame(maxWidth: 560)
        .background(WorkspaceChrome.surface(in: scheme, tint: 0.10),
                    in: .rect(cornerRadius: WorkspaceChrome.cornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: WorkspaceChrome.cornerRadius)
                .strokeBorder(OrionColorRole.textPrimary.resolve(in: scheme).opacity(0.12))
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func key(_ label: String, isSummon: Bool) -> some View {
        if isSummon {
            Button(action: summon) { Keycap(label: label, primary: true, isActive: summonID != nil) }
                .buttonStyle(KeycapPress())
                .accessibilityLabel("Summon Waly")
                .help("Summon Waly (⌥)")
                .overlay(alignment: .bottom) {
                    if let summonID {
                        WalyLayer(message: message)
                            .id(summonID)
                            .fixedSize()
                            .offset(y: -Self.keyHeight - OrionSpacing.xxs)
                            .allowsHitTesting(false)
                    }
                }
        } else if let letter = label.first, let tool = WorkspaceTool(key: letter) {
            Button { openTool(tool) } label: { Keycap(label: label, primary: false) }
                .buttonStyle(KeycapPress())
                .accessibilityLabel("Open \(tool.title)")
                .help("Open \(tool.title) (\(label))")
        } else {
            Keycap(label: label, primary: false)
                .accessibilityHidden(true)
        }
    }
}

private struct Keycap: View {
    let label: String
    let primary: Bool
    var isActive = false
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ink = OrionColorRole.textPrimary.resolve(in: scheme)
        let surface = WorkspaceChrome.surface(in: scheme, tint: hovered ? 0.24 : 0.17)
        let shape = RoundedRectangle(cornerRadius: OrionRadius.small)
        KeyboardGlyph(label: label)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(primary ? OrionColor.black.color : ink.opacity(hovered ? 1 : 0.72))
            .background {
                if primary {
                    shape.fill(
                        LinearGradient(
                            colors: [
                                OrionColor.gray.color.mix(with: OrionColor.offWhite.color, by: hovered ? 0.75 : 0.61),
                                OrionColor.gray.color.mix(with: OrionColor.offWhite.color, by: isActive ? 0.24 : 0.42),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(shape.strokeBorder(OrionColor.offWhite.color.opacity(0.42)))
                    .shadow(color: OrionColor.offWhite.color.opacity(hovered ? 0.24 : 0.11), radius: OrionSpacing.xxs)
                } else {
                    shape.fill(surface)
                        .overlay(shape.strokeBorder(ink.opacity(0.10)))
                }
            }
            .shadow(color: OrionColor.black.color.opacity(0.25), radius: 1, y: 1)
            .contentShape(shape)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: OrionMotion.quick), value: hovered)
    }
}

private struct KeycapPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .offset(y: configuration.isPressed && !reduceMotion ? 2 : 0)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: OrionMotion.quick), value: configuration.isPressed)
    }
}
