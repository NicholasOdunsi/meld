import AppKit
import OrionDesignSystem
import SwiftUI

/// Copy and the token list Brand shows.
enum BrandCopy {
    static let empty = "No brand colours found. Orion looks in globals.css or index.css."
    static let other = "Other values"
}

struct BrandToken: Equatable, Sendable, Identifiable {
    var name: String
    var value: String
    var kind: String
    var file: String

    var id: String { file + "\u{1f}" + name }

    /// `.dark` tokens are labelled ` (dark)`. The helper writes the custom property itself.
    var property: String? {
        let prop = name.hasSuffix(" (dark)") ? String(name.dropLast(" (dark)".count)) : name
        guard prop.hasPrefix("--") else { return nil }
        let body = prop.dropFirst(2)
        guard (1...60).contains(body.count) else { return nil }
        let allowed = body.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_")
        }
        return allowed ? prop : nil
    }

    /// True when `setToken` with this row's property would rewrite this row. The helper rewrites the
    /// first declaration of a property across the token files, in the order `tokens` lists them, so a
    /// later row with the same property (a `.dark` copy of a `:root` token, say) stays read-only.
    func isWritable(in tokens: [BrandToken]) -> Bool {
        guard let property else { return false }
        return tokens.first { $0.property == property }?.id == id
    }

    static func acceptable(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 200 && !value.contains(";") && !value.contains("{") && !value.contains("}")
    }
}

/// Turns a token value into a swatch, and a picked colour into `#rrggbb`.
enum BrandColour {
    static func color(from value: String) -> Color? {
        if let hex = normalized(value) { return color(hex: hex) }
        return rgb(value)
    }

    static func normalized(_ value: String?) -> String? {
        guard var digits = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), digits.hasPrefix("#") else { return nil }
        digits.removeFirst()
        if digits.count == 3, digits.allSatisfy(\.isHexDigit) { digits = digits.map { "\($0)\($0)" }.joined() }
        if digits.count == 8, digits.allSatisfy(\.isHexDigit) { digits = String(digits.prefix(6)) }
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + digits
    }

    static func hex(from color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return "#" + byte(rgb.redComponent) + byte(rgb.greenComponent) + byte(rgb.blueComponent)
    }

    private static func color(hex: String) -> Color? {
        guard let value = UInt64(hex.dropFirst(), radix: 16) else { return nil }
        return Color(.sRGB, red: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255,
                     blue: Double(value & 0xff) / 255, opacity: 1)
    }

    private static func byte(_ component: CGFloat) -> String {
        let value = min(255, max(0, Int((Double(component) * 255).rounded())))
        let text = String(value, radix: 16)
        return value < 16 ? "0" + text : text
    }

    private static func rgb(_ value: String) -> Color? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.hasPrefix("rgb"), let open = trimmed.firstIndex(of: "("), let close = trimmed.lastIndex(of: ")"), open < close else { return nil }
        let body = trimmed[trimmed.index(after: open)..<close]
        let parts = body.split { $0 == "," || $0 == "/" || $0.isWhitespace }.map(String.init).filter { !$0.isEmpty }
        guard parts.count >= 3, let red = channel(parts[0]), let green = channel(parts[1]), let blue = channel(parts[2]) else { return nil }
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    private static func channel(_ text: String) -> Double? {
        if text.hasSuffix("%"), let number = Double(text.dropLast()) { return min(max(number / 100, 0), 1) }
        guard let number = Double(text) else { return nil }
        return min(max(number / 255, 0), 1)
    }
}

/// Colours, fonts, and the other tokens Orion found in the project's CSS.
struct BrandTab: View {
    let editor: PreviewEditor
    @State private var loaded = false
    @Environment(\.colorScheme) private var scheme

    private var colours: [BrandToken] { editor.brandTokens.filter { $0.kind == "colour" } }
    private var fonts: [BrandToken] { editor.brandTokens.filter { $0.kind == "font" } }
    private var others: [BrandToken] { editor.brandTokens.filter { $0.kind != "colour" && $0.kind != "font" } }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.md) {
            if loaded, editor.brandReason == "no-tokens" {
                Text(BrandCopy.empty)
                    .font(OrionFont.ui(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if loaded {
                if !colours.isEmpty { colourGroup }
                if !fonts.isEmpty { fontGroup }
                if !others.isEmpty { otherGroup }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Brand")
        .task(id: editor.starID) { await load() }
    }

    private var colourGroup: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            BrandHeading(title: "Colours")
            ForEach(colours) { token in
                BrandColourRow(token: token, enabled: editsEnabled && token.isWritable(in: editor.brandTokens)) { value in
                    guard let name = token.property else { return }
                    Task { await editor.handle(.setToken(name: name, value: value)) }
                }
            }
        }
    }

    private var fontGroup: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            BrandHeading(title: "Fonts")
            ForEach(fonts) { token in
                BrandFontRow(token: token, enabled: editsEnabled && token.isWritable(in: editor.brandTokens)) { value in
                    guard let name = token.property else { return }
                    Task { await editor.handle(.setToken(name: name, value: value)) }
                }
            }
        }
    }

    private var otherGroup: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: OrionSpacing.xs) {
                ForEach(others) { token in
                    BrandReadOnlyRow(name: token.name, value: token.value)
                }
            }
            .padding(.top, OrionSpacing.xxs)
        } label: {
            Text(BrandCopy.other)
                .font(OrionFont.ui(size: 12, weight: .semibold))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
        }
    }

    private var editsEnabled: Bool {
        editor.selection?.locked == nil && editor.selection?.pending != true
    }

    private func load() async {
        loaded = false
        await editor.handle(.tokens)
        guard !Task.isCancelled else { return }
        loaded = true
    }
}

private struct BrandHeading: View {
    let title: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(title)
            .font(OrionFont.ui(size: 12, weight: .semibold))
            .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
    }
}

private struct BrandColourRow: View {
    let token: BrandToken
    let enabled: Bool
    let commit: (String) -> Void
    @State private var colour: Color
    @State private var openedHex: String?
    @State private var tracking = false
    @Environment(\.colorScheme) private var scheme

    init(token: BrandToken, enabled: Bool, commit: @escaping (String) -> Void) {
        self.token = token
        self.enabled = enabled
        self.commit = commit
        let start = BrandColour.color(from: token.value) ?? Color(.sRGB, red: 0, green: 0, blue: 0, opacity: 1)
        _colour = State(initialValue: start)
    }

    var body: some View {
        HStack(alignment: .center, spacing: OrionSpacing.xs) {
            ColorPicker(token.name, selection: $colour, supportsOpacity: false)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("\(token.name) colour")
                .disabled(!enabled)
            VStack(alignment: .leading, spacing: 0) {
                Text(token.name)
                    .font(OrionFont.ui(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(shown)
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: token.value) { _, newValue in
            guard let next = BrandColour.color(from: newValue) else { return }
            colour = next
            openedHex = BrandColour.hex(from: next)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard enabled, note.object is NSColorPanel else { return }
            notePanel()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSColorPanel.colorDidChangeNotification)) { _ in
            guard enabled, NSColorPanel.shared.isKeyWindow else { return }
            if tracking {
                colour = Color(nsColor: NSColorPanel.shared.color)
            } else {
                notePanel()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard note.object is NSColorPanel else { return }
            finish()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            guard note.object is NSColorPanel, !NSColorPanel.shared.isVisible else { return }
            finish()
        }
    }

    /// The swatch follows the drag. The label keeps the saved value until the colour actually moves.
    private var shown: String {
        guard tracking, let hex = BrandColour.hex(from: colour), hex != openedHex else { return token.value }
        return hex
    }

    /// Starts tracking when the shared panel is showing this row's colour.
    private func notePanel() {
        let panelHex = BrandColour.hex(from: Color(nsColor: NSColorPanel.shared.color))
        let rowHex = BrandColour.hex(from: colour)
        guard panelHex != nil, panelHex == rowHex else { return }
        openedHex = panelHex
        tracking = true
    }

    /// One send when the picker closes, and only if the colour changed.
    private func finish() {
        guard tracking else { return }
        let opened = openedHex
        tracking = false
        let current = Color(nsColor: NSColorPanel.shared.color)
        colour = current
        guard let hex = BrandColour.hex(from: current), hex != opened, BrandToken.acceptable(hex) else { return }
        openedHex = hex
        commit(hex)
    }
}

private struct BrandFontRow: View {
    let token: BrandToken
    let enabled: Bool
    let commit: (String) -> Void
    @State private var draft: String
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    init(token: BrandToken, enabled: Bool, commit: @escaping (String) -> Void) {
        self.token = token
        self.enabled = enabled
        self.commit = commit
        _draft = State(initialValue: token.value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            Text(token.name)
                .font(OrionFont.ui(size: 12, weight: .semibold))
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                .lineLimit(1)
            TextField(token.name, text: $draft)
                .textFieldStyle(.plain)
                .font(OrionFont.ui(size: 13))
                .autocorrectionDisabled()
                .padding(.horizontal, OrionSpacing.xs)
                .padding(.vertical, OrionSpacing.xxs)
                .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
                .overlay {
                    RoundedRectangle(cornerRadius: OrionRadius.small)
                        .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: focused ? OrionSize.focusBorder : OrionSize.border)
                }
                .focused($focused)
                .disabled(!enabled)
                .onSubmit(submit)
                .onChange(of: token.value) { _, newValue in draft = newValue }
                .accessibilityLabel(token.name)
        }
    }

    private func submit() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, value != token.value, BrandToken.acceptable(value) else { return }
        commit(value)
    }
}

private struct BrandReadOnlyRow: View {
    let name: String
    let value: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name)
                .font(OrionFont.ui(size: 12, weight: .semibold))
                .lineLimit(1)
            Text(value)
                .font(OrionFont.ui(size: 12))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
