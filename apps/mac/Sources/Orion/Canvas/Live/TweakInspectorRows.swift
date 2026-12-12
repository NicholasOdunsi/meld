import OrionDesignSystem
import SwiftUI

/// The shared number field for a live tweak. A drag on the handle shows the number as it moves and sends one
/// tweak when it ends, since each tweak rebuilds the screen. Typing and arrow keys send once, as before.
struct TweakNumberField: View {
    let label: String
    var icon: OrionIcon?
    let title: String
    let value: Double
    var rules = InspectorNumberRules()
    var enabled = true
    let commit: (Double) -> Void
    @State private var dragged: Double?

    init(label: String, icon: OrionIcon? = nil, title: String, value: Double, rules: InspectorNumberRules = InspectorNumberRules(),
         enabled: Bool = true, commit: @escaping (Double) -> Void) {
        self.label = label; self.icon = icon; self.title = title; self.value = value; self.rules = rules
        self.enabled = enabled; self.commit = commit
    }

    var body: some View {
        InspectorNumberField(label: label, icon: icon, title: title, value: dragged ?? value, rules: rules, enabled: enabled,
                             scrub: scrub, commit: commit)
    }

    private func scrub(_ phase: InspectorScrub) {
        switch phase {
        case .began:
            dragged = value
        case .changed(let next):
            dragged = next
        case .ended:
            let last = dragged
            dragged = nil
            if let last, abs(last - value) > 0.001 { commit(last) }
        }
    }
}

/// The shared colour row (swatch, hex, picker popover) for a live tweak. `value` nil is no colour (None).
/// A picker drag shows here and sends one `#rrggbb` when it ends; typed hex codes and presets send at once.
struct TweakColourField: View {
    let title: String
    let value: String?
    var enabled = true
    let onCommit: (String) -> Void
    @State private var dragged: String?

    var body: some View {
        InspectorColourField(title: title, value: dragged ?? value, emptyLabel: "None", isNone: (dragged ?? value) == nil,
                             enabled: enabled, onEvent: handle)
    }

    private func handle(_ event: ColourPickerEvent) {
        switch event {
        case .began:
            dragged = value
        case .changed(let hex):
            dragged = LiveTweakModel.normalizedHex(hex) ?? dragged
        case .ended, .closed:
            guard let hex = dragged else { return }
            dragged = nil
            choose(hex)
        case .committed(let hex):
            dragged = nil
            if let hex = LiveTweakModel.normalizedHex(hex) { choose(hex) }
        }
    }

    private func choose(_ hex: String) {
        guard enabled, hex != value else { return }
        onCommit(hex)
    }
}

/// A text run of the picked element. Commits once, on Return or blur, and only when it changed.
struct TweakTextField: View {
    let title: String
    var showsTitle = false
    let incoming: String
    let enabled: Bool
    let onCommit: (String) -> Void
    @State private var draft: String
    @State private var submitted: String
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    init(title: String, showsTitle: Bool = false, incoming: String, enabled: Bool, onCommit: @escaping (String) -> Void) {
        self.title = title
        self.showsTitle = showsTitle
        self.incoming = incoming
        self.enabled = enabled
        self.onCommit = onCommit
        _draft = State(initialValue: incoming)
        _submitted = State(initialValue: incoming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            if showsTitle {
                Text(title)
                    .font(Inspector.captionFont)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .accessibilityHidden(true)
            }
            TextField(title, text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(Inspector.valueFont)
                .lineLimit(1...6)
                .autocorrectionDisabled()
                .padding(.vertical, OrionSpacing.xxs)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .inspectorFieldBox(focused: focused, onTap: { focusInspectorField($focused, selectAll: false) })
                .inspectorFieldTap($focused, selectAll: false)
                .focused($focused)
                .onSubmit(commit)
                .accessibilityLabel(title)
        }
        .disabled(!enabled)
        .onChange(of: incoming) { _, newValue in
            guard !focused else { return }
            draft = newValue
            submitted = newValue
        }
        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
    }

    private func commit() {
        let current = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, next != submitted.trimmingCharacters(in: .whitespacesAndNewlines), next != current else {
            draft = incoming
            submitted = incoming
            return
        }
        draft = next
        submitted = next
        onCommit(next)
    }
}

/// A small icon-only button, as in the shape panel's footer. Dimmed while it can't be used.
struct TweakIconButton: View {
    let icon: OrionIcon
    let label: String
    var enabled = true
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Label {
                Text(label)
            } icon: {
                OrionIconView(icon)
            }
            .labelStyle(.iconOnly)
            .foregroundStyle((enabled ? OrionColorRole.textPrimary : OrionColorRole.textSecondary).resolve(in: scheme))
            .opacity(enabled ? 1 : 0.5)
            .frame(width: Inspector.fieldHeight, height: Inspector.fieldHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(label)
    }
}
