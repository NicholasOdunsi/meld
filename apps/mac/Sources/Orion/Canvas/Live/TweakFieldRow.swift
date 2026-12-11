import AppKit
import OrionDesignSystem
import SwiftUI

/// One control in the tweak panel. A commit happens once, on Return, blur, a step, or a colour choice.
struct TweakFieldRow: View {
    let row: TweakPanelModel.Row
    var enabled: Bool = true
    var detail: String? = nil
    let onCommit: (String) -> Void

    var body: some View {
        switch row {
        case .text(let index, let value):
            TweakValueRow(title: index == 0 ? "Text" : "Text \(index + 1)", incoming: value, enabled: enabled,
                          accept: Self.trimmed, onCommit: onCommit)
        case .colour(let field, let value):
            TweakColourRow(title: field == "backgroundColor" ? "Background" : "Text colour", value: value,
                           enabled: enabled, onCommit: onCommit)
        case .number(let field, let value, let unit):
            TweakNumberRow(title: Self.numberTitle(field), value: value, unit: unit, stepped: field == "fontSize",
                           enabled: enabled, onCommit: onCommit)
        case .weight(let value):
            TweakChoiceRow(title: "Weight", selection: Self.listed(value, Self.weightValues), options: Self.weights,
                           enabled: enabled, onCommit: onCommit)
        case .family(let value):
            TweakChoiceRow(title: "Font", selection: Self.familyKey(value), options: Self.families,
                           enabled: enabled, onCommit: onCommit)
        case .readOnly(let field):
            TweakLabeledValue(title: Self.readOnlyTitle(field), value: detail)
        }
    }

    static let weights: [(value: String, label: String)] = [("400", "400"), ("500", "500"), ("600", "600"), ("700", "700")]
    static let families: [(value: String, label: String)] = [("sans", "Sans"), ("serif", "Serif"), ("mono", "Mono")]
    /// `FAMILY_STACKS` in `packages/screen-runtime/src/edit/style.ts`.
    static let familyStacks = [
        "sans": "ui-sans-serif, system-ui, sans-serif",
        "serif": "ui-serif, Georgia, serif",
        "mono": "ui-monospace, SFMono-Regular, Menlo, monospace",
    ]
    private static let weightValues = ["400", "500", "600", "700"]

    static func numberTitle(_ field: String) -> String {
        switch field {
        case "fontSize": "Size"
        case "padding": "Padding"
        case "gap": "Gap"
        case "borderRadius": "Corner radius"
        case "width": "Width"
        case "height": "Height"
        default: field
        }
    }

    private static func readOnlyTitle(_ field: String) -> String {
        switch field {
        case "text": "Text"
        case "color": "Text colour"
        case "backgroundColor": "Background"
        case "fontWeight": "Weight"
        case "fontFamily": "Font"
        default: numberTitle(field)
        }
    }

    private static func trimmed(_ raw: String) -> String? { raw.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func listed(_ value: String?, _ options: [String]) -> String? {
        guard let value else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return options.contains(clean) ? clean : nil
    }

    static func familyKey(_ value: String?) -> String? {
        guard let value else { return nil }
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if familyStacks[clean] != nil { return clean }
        return familyStacks.first { $0.value == clean }?.key
    }
}

/// A plain text box. Return submits. The "Tell Orion" line uses it too.
/// A click anywhere in the box focuses it. Number rows select the whole value.
struct TweakTextInput: View {
    let title: String
    @Binding var text: String
    var alignment: TextAlignment = .leading
    var expands: Bool = true
    var selectAllOnFocus = false
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.plain)
            .font(Inspector.valueFont)
            .multilineTextAlignment(alignment)
            .autocorrectionDisabled()
            // The box adds its own side padding, so the outer width matches the old 48–72pt.
            .frame(minWidth: expands ? 0 : OrionSpacing.xl,
                   maxWidth: expands ? .infinity : OrionSpacing.xxl + OrionSpacing.xs,
                   maxHeight: .infinity,
                   alignment: alignment == .trailing ? .trailing : .leading)
            .inspectorFieldBox(focused: focused.wrappedValue, onTap: {
                focusInspectorField(focused, selectAll: selectAllOnFocus)
            })
            .inspectorFieldTap(focused, selectAll: selectAllOnFocus)
            .focused(focused)
            .onSubmit(onSubmit)
            .accessibilityLabel(title)
    }
}

/// Text or number. `accept` returns the value to send, or nil to put the field back.
private struct TweakValueRow: View {
    let title: String
    let incoming: String
    let enabled: Bool
    var alignment: TextAlignment = .leading
    var expands: Bool = true
    var selectAllOnFocus = false
    let accept: (String) -> String?
    let onCommit: (String) -> Void
    @State private var draft: String
    @State private var submitted: String
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    init(title: String, incoming: String, enabled: Bool, alignment: TextAlignment = .leading, expands: Bool = true,
         selectAllOnFocus: Bool = false, accept: @escaping (String) -> String?, onCommit: @escaping (String) -> Void) {
        self.title = title
        self.incoming = incoming
        self.enabled = enabled
        self.alignment = alignment
        self.expands = expands
        self.selectAllOnFocus = selectAllOnFocus
        self.accept = accept
        self.onCommit = onCommit
        _draft = State(initialValue: incoming)
        _submitted = State(initialValue: incoming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            if expands {
                Text(title)
                    .font(Inspector.labelFont)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            TweakTextInput(title: title, text: $draft, alignment: alignment, expands: expands,
                           selectAllOnFocus: selectAllOnFocus, focused: $focused, onSubmit: commit)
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
        let current = accept(incoming) ?? incoming
        guard enabled, let next = accept(draft) else {
            draft = current
            submitted = current
            return
        }
        if next == submitted || next == current {
            draft = current
            submitted = current
            return
        }
        draft = next
        submitted = next
        onCommit(next)
    }
}

private struct TweakNumberRow: View {
    let title: String
    let value: String?
    let unit: String
    let stepped: Bool
    let enabled: Bool
    let onCommit: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    private var shown: String { TweakNumber.shown(value) }

    var body: some View {
        InspectorRow(title: title) {
            TweakValueRow(title: title, incoming: shown, enabled: enabled, alignment: .trailing, expands: false,
                          selectAllOnFocus: true, accept: TweakNumber.canonical, onCommit: onCommit)
                .monospacedDigit()
            if TweakNumber.canonical(shown) != nil || shown.isEmpty {
                Text(unit).font(Inspector.labelFont).foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            if stepped {
                Stepper(title, onIncrement: { step(1) }, onDecrement: { step(-1) })
                    .labelsHidden()
                    .controlSize(.small)
                    .accessibilityLabel(title)
            }
        }
        .disabled(!enabled)
    }

    private func step(_ delta: Int) {
        guard enabled else { return }
        let base = Int((Double(TweakNumber.canonical(shown) ?? "") ?? 0).rounded(.towardZero))
        let next = String(max(0, base + delta))
        guard next != (TweakNumber.canonical(shown) ?? shown) else { return }
        onCommit(next)
    }
}

private struct TweakChoiceRow: View {
    let title: String
    let source: String?
    let options: [(value: String, label: String)]
    let enabled: Bool
    let onCommit: (String) -> Void
    @State private var selection: String?
    @State private var committed: String?

    init(title: String, selection: String?, options: [(value: String, label: String)], enabled: Bool,
         onCommit: @escaping (String) -> Void) {
        self.title = title
        self.source = selection
        self.options = options
        self.enabled = enabled
        self.onCommit = onCommit
        _selection = State(initialValue: selection)
        _committed = State(initialValue: selection)
    }

    var body: some View {
        InspectorRow(title: title) {
            Picker(title, selection: binding) {
                ForEach(options, id: \.value) { option in Text(option.label).tag(Optional(option.value)) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .accessibilityLabel(title)
            .fixedSize()
        }
        .disabled(!enabled)
        .onChange(of: source) { _, newValue in
            selection = newValue
            committed = newValue
        }
    }

    private var binding: Binding<String?> {
        Binding(get: { selection }, set: { newValue in
            selection = newValue
            guard enabled, let newValue, newValue != committed else { return }
            committed = newValue
            onCommit(newValue)
        })
    }
}

private struct TweakColourRow: View {
    let title: String
    let value: String?
    let enabled: Bool
    let onCommit: (String) -> Void
    @State private var committed: String?
    /// The colour under the pointer while the picker is dragged. Sent once, when the drag ends.
    @State private var dragged: String?
    @Environment(\.colorScheme) private var scheme

    init(title: String, value: String?, enabled: Bool, onCommit: @escaping (String) -> Void) {
        self.title = title
        self.value = value
        self.enabled = enabled
        self.onCommit = onCommit
        _committed = State(initialValue: TweakColour.normalized(value))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            InspectorRow(title: title) {
                InspectorColourField(title: title, value: dragged ?? committed, emptyLabel: "", enabled: enabled, onEvent: handle)
                    .frame(width: OrionSpacing.xxl * 2 + OrionSpacing.xs)
            }
            HStack(spacing: OrionSpacing.xxs) {
                ForEach(BoardPalette.swatches, id: \.self) { hex in
                    Button { choose(hex) } label: { swatch(hex) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(hex)
                        .accessibilityAddTraits(committed == hex ? .isSelected : [])
                }
            }
        }
        .disabled(!enabled)
        .onChange(of: value) { _, newValue in committed = TweakColour.normalized(newValue) }
    }

    /// Typed hex codes and presets send at once. A drag shows here and sends when it ends.
    private func handle(_ event: ColourPickerEvent) {
        switch event {
        case .began:
            dragged = committed
        case .changed(let hex):
            dragged = hex
        case .ended, .closed:
            guard let hex = dragged else { return }
            dragged = nil
            choose(hex)
        case .committed(let hex):
            dragged = nil
            choose(hex)
        }
    }

    private func swatch(_ hex: String) -> some View {
        let selected = committed == hex
        return RoundedRectangle(cornerRadius: OrionRadius.small)
            .fill(InspectorColour.color(hex) ?? Color.clear)
            .frame(width: OrionSpacing.md, height: OrionSpacing.md)
            .overlay {
                RoundedRectangle(cornerRadius: OrionRadius.small).strokeBorder(
                    selected ? OrionColorRole.textPrimary.resolve(in: scheme) : OrionColorRole.border.resolve(in: scheme),
                    lineWidth: selected ? OrionSize.focusBorder : OrionSize.border)
            }
    }

    private func choose(_ hex: String) {
        guard enabled, hex != committed else { return }
        committed = hex
        onCommit(hex)
    }
}

private struct TweakLabeledValue: View {
    let title: String
    let value: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        InspectorRow(title: title) {
            if let value, !value.isEmpty {
                Text(value).font(Inspector.valueFont).foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme)).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private enum TweakNumber {
    static func shown(_ value: String?) -> String {
        guard let value else { return "" }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return canonical(trimmed) ?? trimmed
    }

    /// A whole or decimal number, without a trailing `px`. Nil when it is not a number.
    static func canonical(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasSuffix("px") { text = String(text.dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines) }
        guard text.wholeMatch(of: /^(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)$/) != nil else { return nil }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard let first = parts.first else { return nil }
        let whole = String(first).replacing(/^0+/, with: "")
        let integer = whole.isEmpty ? "0" : whole
        guard parts.count > 1 else { return integer }
        let fraction = String(parts[1]).replacing(/0+$/, with: "")
        return fraction.isEmpty ? integer : "\(integer).\(fraction)"
    }
}

private enum TweakColour {
    static func normalized(_ value: String?) -> String? {
        guard var digits = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), digits.hasPrefix("#") else { return nil }
        digits.removeFirst()
        if digits.count == 3, digits.allSatisfy(\.isHexDigit) { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + digits
    }
}
