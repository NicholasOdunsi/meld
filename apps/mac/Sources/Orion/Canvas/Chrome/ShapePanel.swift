import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// What the shape panel shows for the current selection. A nil value means "mixed".
struct ShapePanelModel {
    let controls: BoardControls
    let stroke: String?
    /// `.some(nil)` = no fill, `nil` = mixed.
    let fill: String??
    let strokeWidth: Double?
    let strokeStyle: String?
    let rounded: Bool?
    let opacity: Double?
    let fontSize: Double?

    init(selected: [BoardElement]) {
        let applicable = selected.filter { BoardControls.applicable(to: $0).panel }
        var union = BoardControls(panel: false, fill: false, stroke: false, thickness: false, style: false, corners: false, opacity: false, fontSize: false)
        for element in applicable {
            let c = BoardControls.applicable(to: element)
            union.panel = union.panel || c.panel; union.fill = union.fill || c.fill; union.stroke = union.stroke || c.stroke
            union.thickness = union.thickness || c.thickness; union.style = union.style || c.style
            union.corners = union.corners || c.corners; union.opacity = union.opacity || c.opacity; union.fontSize = union.fontSize || c.fontSize
        }
        controls = union
        func agreed<T: Equatable>(_ values: [T]) -> T? { values.first.flatMap { first in values.allSatisfy { $0 == first } ? first : nil } }
        stroke = agreed(applicable.map(\.strokeColor))
        let fills: [String?] = applicable.filter { BoardControls.applicable(to: $0).fill }.map { $0.backgroundColor == "transparent" ? nil : $0.backgroundColor }
        fill = fills.isEmpty ? nil : (fills.allSatisfy { $0 == fills[0] } ? .some(fills[0]) : nil)
        strokeWidth = agreed(applicable.map(\.strokeWidth))
        strokeStyle = agreed(applicable.map(\.strokeStyle))
        rounded = agreed(applicable.filter { $0.kind == .rectangle }.map { $0.roundness != nil })
        opacity = agreed(applicable.map(\.opacity))
        fontSize = agreed(applicable.filter { $0.kind == .text }.map(\.fontSize))
    }
}

/// Stroke, fill and type controls for the current selection.
struct ShapePanel: View {
    let store: BoardStore
    /// The board's pointer session. Kept so chrome can share one interaction with the board.
    let interaction: BoardInteraction

    @Environment(\.colorScheme) private var scheme
    @State private var fillColor = Color.white
    @State private var strokeColor = Color.black
    @State private var thickness = 2.0
    @State private var thicknessShown = false
    @State private var fontSize = 20.0
    @State private var fontSizeShown = false
    @State private var strokeStyle: String?
    @State private var rounded: Bool?
    @State private var opacityDraft = 100.0
    @State private var opacityEditing = false

    private var model: ShapePanelModel {
        ShapePanelModel(selected: store.selectedElements)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.md) {
            if model.controls.fontSize {
                PanelSection(title: "Text") {
                    WholeStepper(title: "Size", range: 8...200, value: $fontSize, shown: fontSizeShown, commit: commitFontSize)
                }
            }
            if model.controls.fill {
                PanelSection(title: "Fill") { fillSection }
            }
            if model.controls.stroke || model.controls.thickness || model.controls.style {
                PanelSection(title: "Stroke") { strokeSection }
            }
            if model.controls.corners {
                PanelSection(title: "Corners") { cornersPicker }
            }
            if model.controls.opacity {
                PanelSection(title: "Appearance") { opacitySection }
            }
            footer
        }
        .padding(OrionSpacing.sm)
        .frame(width: 240, alignment: .leading)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .background(WorkspaceChrome.surface(in: scheme), in: .rect(cornerRadius: OrionRadius.medium))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.medium)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme))
        }
        .onChange(of: model.strokeWidth, initial: true) { _, value in syncThickness(value) }
        .onChange(of: model.fontSize, initial: true) { _, value in syncFontSize(value) }
        .onChange(of: model.strokeStyle, initial: true) { _, value in strokeStyle = value }
        .onChange(of: model.rounded, initial: true) { _, value in rounded = value }
        .onChange(of: model.opacity, initial: true) { _, value in
            guard !opacityEditing, let value else { return }
            opacityDraft = min(100, max(0, value))
        }
        .onChange(of: fillHex, initial: true) { _, hex in syncFill(hex) }
        .onChange(of: strokeHex, initial: true) { _, hex in syncStroke(hex) }
    }

    private var fillHex: String? {
        if case .some(.some(let hex)) = model.fill { return hex.lowercased() }
        return nil
    }

    private var strokeHex: String? { model.stroke?.lowercased() }

    private var fillIsNone: Bool { model.fill == .some(nil) }

    private var fillSection: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(spacing: OrionSpacing.xs) {
                Button(action: clearFill) {
                    Text("None")
                        .font(OrionFont.ui(size: 12, weight: fillIsNone ? .semibold : .regular))
                        .padding(.horizontal, OrionSpacing.xs)
                        .padding(.vertical, OrionSpacing.xxs)
                        .background(fillIsNone ? OrionColorRole.selection.resolve(in: scheme).opacity(0.18) : Color.clear, in: .rect(cornerRadius: OrionRadius.small))
                        .overlay {
                            RoundedRectangle(cornerRadius: OrionRadius.small)
                                .strokeBorder(OrionColorRole.border.resolve(in: scheme))
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(fillIsNone ? .isSelected : [])
                Spacer(minLength: OrionSpacing.xs)
                ColorPicker("Fill", selection: fillBinding, supportsOpacity: false)
                    .labelsHidden()
                    .accessibilityLabel("Fill")
            }
            SwatchRow(selected: fillHex, choose: chooseFill)
        }
    }

    private var strokeSection: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            if model.controls.stroke {
                HStack(spacing: OrionSpacing.xs) {
                    SwatchRow(selected: strokeHex, choose: chooseStroke)
                    Spacer(minLength: OrionSpacing.xxs)
                    ColorPicker("Stroke", selection: strokeBinding, supportsOpacity: false)
                        .labelsHidden()
                        .accessibilityLabel("Stroke")
                }
            }
            if model.controls.thickness {
                WholeStepper(title: "Thickness", range: 1...8, value: $thickness, shown: thicknessShown, commit: commitThickness)
            }
            if model.controls.style { stylePicker }
        }
    }

    private var stylePicker: some View {
        Picker("Style", selection: styleBinding) {
            Text("Solid").tag(Optional("solid"))
            Text("Dashed").tag(Optional("dashed"))
            Text("Dotted").tag(Optional("dotted"))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Style")
    }

    private var cornersPicker: some View {
        Picker("Corners", selection: cornerBinding) {
            Text("Square").tag(Optional(false))
            Text("Rounded").tag(Optional(true))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Corners")
    }

    private var opacitySection: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            HStack {
                Text("Opacity")
                    .font(OrionFont.ui(size: 13))
                Spacer(minLength: OrionSpacing.xs)
                Text(opacityText)
                    .font(OrionFont.ui(size: 13))
            }
            Slider(value: $opacityDraft, in: 0...100, onEditingChanged: opacityEditingChanged)
                .accessibilityLabel("Opacity")
                .accessibilityValue(opacityText)
        }
    }

    private var opacityText: String {
        let value = opacityEditing ? Optional(opacityDraft) : model.opacity
        guard let value else { return "" }
        return "\(Int(value.rounded()))%"
    }

    private var footer: some View {
        HStack(spacing: OrionSpacing.xxs) {
            PanelIconButton(icon: .copy, label: "Duplicate (⌘D)", action: duplicate)
            PanelIconButton(icon: .arrowLineUp, label: "Bring to front", action: bringToFront)
            PanelIconButton(icon: .arrowLineDown, label: "Send to back", action: sendToBack)
            PanelIconButton(icon: .trash, label: "Delete (⌫)", action: deleteSelection)
            Spacer(minLength: 0)
        }
    }

    private var fillBinding: Binding<Color> {
        Binding(get: { fillColor }, set: { newValue in
            fillColor = newValue
            guard let hex = HexColour.string(from: newValue), fillHex != hex else { return }
            apply(.fill(hex))
        })
    }

    private var strokeBinding: Binding<Color> {
        Binding(get: { strokeColor }, set: { newValue in
            strokeColor = newValue
            guard let hex = HexColour.string(from: newValue), strokeHex != hex else { return }
            apply(.stroke(hex))
        })
    }

    private var styleBinding: Binding<String?> {
        Binding(get: { strokeStyle }, set: { newValue in
            strokeStyle = newValue
            guard let newValue, newValue != model.strokeStyle else { return }
            apply(.strokeStyle(newValue))
        })
    }

    private var cornerBinding: Binding<Bool?> {
        Binding(get: { rounded }, set: { newValue in
            rounded = newValue
            guard let newValue, newValue != model.rounded else { return }
            apply(.rounded(newValue))
        })
    }

    private func clearFill() { apply(.fill(nil)) }
    private func chooseFill(_ hex: String) { apply(.fill(hex)) }
    private func chooseStroke(_ hex: String) { apply(.stroke(hex)) }

    private func commitThickness(_ value: Double) {
        thicknessShown = true
        apply(.strokeWidth(value))
    }

    private func commitFontSize(_ value: Double) {
        fontSizeShown = true
        apply(.fontSize(value))
    }

    private func opacityEditingChanged(_ editing: Bool) {
        opacityEditing = editing
        if !editing { apply(.opacity(opacityDraft)) }
    }

    private func apply(_ change: BoardStyleChange) {
        let selection = store.selection
        let ids = store.ids
        store.edit { BoardEditing.apply(change, to: selection, in: &$0, ids: ids, measureText: BoardTextLayout.size(of:)) }
        switch change {
        case .fill(let colour): store.style.backgroundColor = colour ?? "transparent"
        case .stroke(let colour): store.style.strokeColor = colour
        case .strokeWidth(let width): store.style.strokeWidth = min(8, max(1, width))
        case .strokeStyle(let style): store.style.strokeStyle = style
        case .rounded(let rounded): store.style.rounded = rounded
        case .opacity(let opacity): store.style.opacity = min(100, max(0, opacity))
        case .fontSize(let size): store.style.fontSize = min(200, max(8, size))
        }
    }

    private func syncThickness(_ value: Double?) {
        if let value {
            thickness = min(8, max(1, value))
            thicknessShown = true
        } else {
            thicknessShown = false
        }
    }

    private func syncFontSize(_ value: Double?) {
        if let value {
            fontSize = min(200, max(8, value))
            fontSizeShown = true
        } else {
            fontSizeShown = false
        }
    }

    private func syncFill(_ hex: String?) {
        guard let hex, let colour = HexColour.color(hex), HexColour.string(from: fillColor) != hex else { return }
        fillColor = colour
    }

    private func syncStroke(_ hex: String?) {
        guard let hex, let colour = HexColour.color(hex), HexColour.string(from: strokeColor) != hex else { return }
        strokeColor = colour
    }

    private func duplicate() {
        let selection = store.selection
        var copies: Set<String> = []
        store.edit { copies = BoardEditing.duplicate(selection, in: &$0, ids: store.ids) }
        if !copies.isEmpty { store.select(copies) }
    }

    private func bringToFront() {
        let selection = store.selection
        store.edit { BoardEditing.bringToFront(selection, in: &$0) }
    }

    private func sendToBack() {
        let selection = store.selection
        store.edit { BoardEditing.sendToBack(selection, in: &$0) }
    }

    private func deleteSelection() {
        let selection = store.selection
        store.edit { BoardEditing.delete(selection, in: &$0, ids: store.ids) }
        store.select([])
    }
}

private struct PanelSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            Text(title)
                .font(OrionFont.ui(size: 12, weight: .semibold))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WholeStepper: View {
    let title: String
    let range: ClosedRange<Double>
    @Binding var value: Double
    let shown: Bool
    let commit: (Double) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            Text(title)
                .font(OrionFont.ui(size: 13))
            Spacer(minLength: OrionSpacing.xs)
            Text(shown ? String(Int(value.rounded())) : " ")
                .font(OrionFont.ui(size: 13))
                .frame(minWidth: OrionSpacing.lg, alignment: .trailing)
            Stepper(title, value: Binding(
                get: { value },
                set: { newValue in
                    value = newValue
                    commit(newValue)
                }
            ), in: range, step: 1)
            .labelsHidden()
        }
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
    }
}

private struct SwatchRow: View {
    let selected: String?
    let choose: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            ForEach(BoardPalette.swatches, id: \.self) { hex in
                Button { choose(hex) } label: {
                    RoundedRectangle(cornerRadius: OrionRadius.small)
                        .fill(HexColour.color(hex) ?? Color.clear)
                        .frame(width: OrionSpacing.md, height: OrionSpacing.md)
                        .overlay {
                            RoundedRectangle(cornerRadius: OrionRadius.small)
                                .strokeBorder(border(for: hex), lineWidth: selected == hex ? 2 : 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hex)
                .accessibilityAddTraits(selected == hex ? .isSelected : [])
            }
        }
    }

    private func border(for hex: String) -> Color {
        if selected == hex {
            OrionColorRole.textPrimary.resolve(in: scheme)
        } else {
            OrionColorRole.border.resolve(in: scheme)
        }
    }
}

private struct PanelIconButton: View {
    let icon: OrionIcon
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(label)
            } icon: {
                OrionIconView(icon)
            }
            .labelStyle(.iconOnly)
            .frame(width: OrionSpacing.xl, height: OrionSpacing.xl)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
    }
}

private enum HexColour {
    static func color(_ hex: String) -> Color? {
        var digits = hex.lowercased()
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, let value = UInt64(digits, radix: 16) else { return nil }
        let red = Double((value >> 16) & 0xff) / 255
        let green = Double((value >> 8) & 0xff) / 255
        let blue = Double(value & 0xff) / 255
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    static func string(from color: Color) -> String? {
        let nsColor = NSColor(color)
        guard let rgb = nsColor.usingColorSpace(.sRGB) else { return nil }
        return "#" + byte(rgb.redComponent) + byte(rgb.greenComponent) + byte(rgb.blueComponent)
    }

    private static func byte(_ component: CGFloat) -> String {
        let value = min(255, max(0, Int((Double(component) * 255).rounded())))
        let text = String(value, radix: 16)
        return value < 16 ? "0" + text : text
    }
}
