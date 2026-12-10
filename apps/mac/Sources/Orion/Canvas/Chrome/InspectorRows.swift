import OrionDesignSystem
import SwiftUI

/// The look shared by the shape, tweak and preview edit panels: a header with an optional trailing
/// control, compact rows, and a hairline under each block.
enum Inspector {
    /// Panel width. The Styles tab measures its chips against this.
    static let width: CGFloat = 240
    /// Height of one compact field.
    static let fieldHeight = OrionSpacing.lg
    @MainActor static var titleFont: Font { OrionFont.ui(size: 12, weight: .semibold) }
    @MainActor static var labelFont: Font { OrionFont.ui(size: 12) }
    @MainActor static var valueFont: Font { OrionFont.ui(size: 12) }
}

/// One block of the inspector. The title sits on the left, `accessory` on the right.
struct InspectorSection<Accessory: View, Content: View>: View {
    let title: String
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(spacing: OrionSpacing.xxs) {
                Text(title)
                    .font(Inspector.titleFont)
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: OrionSpacing.xs)
                accessory()
            }
            .frame(minHeight: Inspector.fieldHeight)
            content()
        }
        .padding(.horizontal, OrionSpacing.sm)
        .padding(.top, OrionSpacing.xs)
        .padding(.bottom, OrionSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { InspectorHairline() }
    }
}

extension InspectorSection where Accessory == EmptyView {
    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, accessory: { EmptyView() }, content: content)
    }
}

/// A one-point rule across the panel.
struct InspectorHairline: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Rectangle()
            .fill(OrionColorRole.border.resolve(in: scheme))
            .frame(height: OrionSize.border)
            .accessibilityHidden(true)
    }
}

/// A row label on the left and its control on the right.
struct InspectorRow<Control: View>: View {
    let title: String
    @ViewBuilder var control: () -> Control
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            Text(title)
                .font(Inspector.labelFont)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .lineLimit(1)
            Spacer(minLength: OrionSpacing.xs)
            control()
        }
        .frame(minHeight: Inspector.fieldHeight)
    }
}

/// The filled box every compact field sits in. A focused field gets the focus ring.
struct InspectorFieldBox: ViewModifier {
    var focused = false
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, OrionSpacing.xs)
            .frame(minHeight: Inspector.fieldHeight)
            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
            .overlay {
                RoundedRectangle(cornerRadius: OrionRadius.small)
                    .strokeBorder(focused ? OrionColorRole.focus.resolve(in: scheme) : Color.clear, lineWidth: OrionSize.border)
            }
    }
}

extension View {
    func inspectorFieldBox(focused: Bool = false) -> some View {
        modifier(InspectorFieldBox(focused: focused))
    }
}

/// A whole number with a short leading letter, such as X or W. Commits once, on Return or blur.
struct InspectorNumberField: View {
    let label: String
    let title: String
    let value: Double
    var enabled = true
    let commit: (Double) -> Void
    @State private var draft = ""
    /// The value the draft started from. A draft equal to it was not typed.
    @State private var base = ""
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            Text(label)
                .font(Inspector.labelFont)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .accessibilityHidden(true)
            TextField(title, text: $draft)
                .textFieldStyle(.plain)
                .font(Inspector.valueFont)
                .monospacedDigit()
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit(submit)
                .accessibilityLabel(title)
        }
        .inspectorFieldBox(focused: focused)
        .frame(maxWidth: .infinity)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .onChange(of: shown, initial: true) { _, text in
            if !focused || draft == base { draft = text }
            base = text
        }
        .onChange(of: focused) { _, isFocused in if !isFocused { submit() } }
    }

    private var shown: String { String(Int(value.rounded())) }

    /// Sends only what was typed and differs, so Return followed by a blur is still one step,
    /// and a field left alone never moves the element back after a drag.
    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, text != base, let next = Double(text), next.isFinite, abs(next - value) > 0.001 else {
            draft = shown
            base = shown
            return
        }
        commit(next)
    }
}
