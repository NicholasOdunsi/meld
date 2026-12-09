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
struct TweakTextInput: View {
    let title: String
    @Binding var text: String
    var alignment: TextAlignment = .leading
    var expands: Bool = true
    var focused: FocusState<Bool>.Binding
    var onSubmit: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TextField(title, text: $text)
            .textFieldStyle(.plain)
            .font(OrionFont.ui(size: 13))
            .multilineTextAlignment(alignment)
            .autocorrectionDisabled()
            .padding(.horizontal, OrionSpacing.xs)
            .padding(.vertical, OrionSpacing.xxs)
            .frame(minWidth: expands ? 0 : OrionSpacing.xxl,
                   maxWidth: expands ? .infinity : OrionSpacing.xxl + OrionSpacing.lg,
                   alignment: alignment == .trailing ? .trailing : .leading)
            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
            .overlay {
                RoundedRectangle(cornerRadius: OrionRadius.small).strokeBorder(
                    OrionColorRole.border.resolve(in: scheme),
                    lineWidth: focused.wrappedValue ? OrionSize.focusBorder : OrionSize.border)
            }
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
    let accept: (String) -> String?
    let onCommit: (String) -> Void
    @State private var draft: String
    @State private var submitted: String
    @FocusState private var focused: Bool

    init(title: String, incoming: String, enabled: Bool, alignment: TextAlignment = .leading, expands: Bool = true,
         accept: @escaping (String) -> String?, onCommit: @escaping (String) -> Void) {
        self.title = title
        self.incoming = incoming
        self.enabled = enabled
        self.alignment = alignment
        self.expands = expands
        self.accept = accept
        self.onCommit = onCommit
        _draft = State(initialValue: incoming)
        _submitted = State(initialValue: incoming)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            if expands { Text(title).font(OrionFont.ui(size: 13)) }
            TweakTextInput(title: title, text: $draft, alignment: alignment, expands: expands, focused: $focused, onSubmit: commit)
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
        HStack(spacing: OrionSpacing.xs) {
            Text(title).font(OrionFont.ui(size: 13))
            Spacer(minLength: OrionSpacing.xs)
            TweakValueRow(title: title, incoming: shown, enabled: enabled, alignment: .trailing, expands: false,
                          accept: TweakNumber.canonical, onCommit: onCommit)
                .monospacedDigit()
            if TweakNumber.canonical(shown) != nil || shown.isEmpty {
                Text(unit).font(OrionFont.ui(size: 13)).foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            if stepped {
                Stepper(title, onIncrement: { step(1) }, onDecrement: { step(-1) }).labelsHidden().accessibilityLabel(title)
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
        HStack(spacing: OrionSpacing.xs) {
            Text(title).font(OrionFont.ui(size: 13))
            Spacer(minLength: OrionSpacing.xs)
            Picker(title, selection: binding) {
                ForEach(options, id: \.value) { option in Text(option.label).tag(Optional(option.value)) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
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
    @State private var picker: Color
    @State private var committed: String?
    @Environment(\.colorScheme) private var scheme

    init(title: String, value: String?, enabled: Bool, onCommit: @escaping (String) -> Void) {
        self.title = title
        self.value = value
        self.enabled = enabled
        self.onCommit = onCommit
        let hex = TweakColour.normalized(value)
        _picker = State(initialValue: hex.flatMap(TweakColour.color) ?? .white)
        _committed = State(initialValue: hex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(spacing: OrionSpacing.xs) {
                Text(title).font(OrionFont.ui(size: 13))
                Spacer(minLength: OrionSpacing.xs)
                ColorPicker(title, selection: pickerBinding, supportsOpacity: false).labelsHidden().accessibilityLabel(title)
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
        .onChange(of: value) { _, newValue in
            let hex = TweakColour.normalized(newValue)
            committed = hex
            guard let hex, let colour = TweakColour.color(hex), TweakColour.hex(from: picker) != hex else { return }
            picker = colour
        }
    }

    private var pickerBinding: Binding<Color> {
        Binding(get: { picker }, set: { newValue in
            picker = newValue
            guard let hex = TweakColour.hex(from: newValue) else { return }
            choose(hex)
        })
    }

    private func swatch(_ hex: String) -> some View {
        let selected = committed == hex
        return RoundedRectangle(cornerRadius: OrionRadius.small)
            .fill(TweakColour.color(hex) ?? Color.clear)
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
        if let colour = TweakColour.color(hex) { picker = colour }
        onCommit(hex)
    }
}

private struct TweakLabeledValue: View {
    let title: String
    let value: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            Text(title).font(OrionFont.ui(size: 13))
            Spacer(minLength: OrionSpacing.xs)
            if let value, !value.isEmpty {
                Text(value).font(OrionFont.ui(size: 13)).foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme)).lineLimit(1)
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

    static func color(_ hex: String) -> Color? {
        guard let normalized = normalized(hex), let value = UInt64(normalized.dropFirst(), radix: 16) else { return nil }
        return Color(.sRGB, red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255,
                     blue: Double(value & 0xff) / 255, opacity: 1)
    }

    static func hex(from color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return "#" + byte(rgb.redComponent) + byte(rgb.greenComponent) + byte(rgb.blueComponent)
    }

    private static func byte(_ component: CGFloat) -> String {
        let value = min(255, max(0, Int((Double(component) * 255).rounded())))
        let text = String(value, radix: 16)
        return value < 16 ? "0" + text : text
    }
}
