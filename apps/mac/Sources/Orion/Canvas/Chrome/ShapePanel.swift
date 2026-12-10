import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The one selected element's box, shown as X, Y, W and H.
struct ShapePanelGeometry: Equatable {
    let id: String
    let box: CGRect
    /// Locked elements stay put.
    let movable: Bool
    /// Matches the board's resize handles: unlocked, unrotated, and not text, whose box follows its words.
    let resizable: Bool
}

/// What the shape panel shows for the current selection. A nil value means "mixed".
struct ShapePanelModel {
    let controls: BoardControls
    /// Nil unless exactly one element is selected.
    let geometry: ShapePanelGeometry?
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
        if selected.count == 1, let only = applicable.first {
            geometry = ShapePanelGeometry(
                id: only.id, box: BoardGeometry.box(of: only), movable: !only.isLocked,
                resizable: !only.isLocked && only.angle == 0 && only.kind != .text)
        } else {
            geometry = nil
        }
    }
}

/// Stroke, fill and type controls for the current selection.
struct ShapePanel: View {
    let store: BoardStore
    /// The board's pointer session. Kept so chrome can share one interaction with the board.
    let interaction: BoardInteraction

    @Environment(\.colorScheme) private var scheme
    /// The colour a picker drag last sent, kept as the default for new shapes when the drag ends.
    @State private var draggedColour: BoardStyleChange?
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
        ScrollView {
            sections
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Inspector.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .onChange(of: model.strokeWidth, initial: true) { _, value in syncThickness(value) }
        .onChange(of: model.fontSize, initial: true) { _, value in syncFontSize(value) }
        .onChange(of: model.strokeStyle, initial: true) { _, value in strokeStyle = value }
        .onChange(of: model.rounded, initial: true) { _, value in rounded = value }
        .onChange(of: model.opacity, initial: true) { _, value in
            guard !opacityEditing, let value else { return }
            opacityDraft = min(100, max(0, value))
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let geometry = model.geometry {
                InspectorSection(title: "Position") { positionFields(geometry) }
                InspectorSection(title: "Size") { sizeFields(geometry) }
            }
            if model.controls.fontSize {
                InspectorSection(title: "Text") {
                    WholeStepper(title: "Size", range: 8...200, value: $fontSize, shown: fontSizeShown, commit: commitFontSize)
                }
            }
            if model.controls.fill {
                InspectorSection(title: "Fill") { noneButton } content: { fillSection }
            }
            if model.controls.stroke || model.controls.thickness || model.controls.style {
                InspectorSection(title: "Stroke") { strokeSection }
            }
            if model.controls.corners {
                InspectorSection(title: "Corners") { cornersPicker }
            }
            if model.controls.opacity {
                InspectorSection(title: "Appearance") { opacitySection }
            }
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fillHex: String? {
        if case .some(.some(let hex)) = model.fill { return hex.lowercased() }
        return nil
    }

    private var strokeHex: String? { model.stroke?.lowercased() }

    private var fillIsNone: Bool { model.fill == .some(nil) }

    private func positionFields(_ geometry: ShapePanelGeometry) -> some View {
        HStack(spacing: OrionSpacing.xs) {
            InspectorNumberField(label: "X", title: "X position", value: geometry.box.minX, enabled: geometry.movable) {
                moveTo(geometry.id, x: $0)
            }
            InspectorNumberField(label: "Y", title: "Y position", value: geometry.box.minY, enabled: geometry.movable) {
                moveTo(geometry.id, y: $0)
            }
        }
        .id(geometry.id)
    }

    private func sizeFields(_ geometry: ShapePanelGeometry) -> some View {
        HStack(spacing: OrionSpacing.xs) {
            InspectorNumberField(label: "W", title: "Width", value: geometry.box.width, enabled: geometry.resizable) {
                resize(geometry.id, width: $0)
            }
            InspectorNumberField(label: "H", title: "Height", value: geometry.box.height, enabled: geometry.resizable) {
                resize(geometry.id, height: $0)
            }
        }
        .id(geometry.id)
    }

    private var noneButton: some View {
        Button(action: clearFill) {
            Text("None")
                .font(OrionFont.ui(size: 12, weight: fillIsNone ? .semibold : .regular))
                .foregroundStyle((fillIsNone ? OrionColorRole.textPrimary : OrionColorRole.textSecondary).resolve(in: scheme))
                .padding(.horizontal, OrionSpacing.xs)
                .frame(minHeight: Inspector.fieldHeight)
                .background(fillIsNone ? OrionColorRole.surfaceStrong.resolve(in: scheme) : Color.clear,
                            in: .rect(cornerRadius: OrionRadius.small))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(fillIsNone ? .isSelected : [])
    }

    private var fillSection: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            InspectorColourField(title: "Fill", value: fillHex, emptyLabel: fillIsNone ? "None" : "Mixed",
                                 isNone: fillIsNone, alpha: true) { event in colourEvent(event) { .fill($0) } }
            SwatchRow(selected: fillHex, choose: chooseFill)
        }
    }

    private var strokeSection: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            if model.controls.stroke {
                InspectorColourField(title: "Stroke", value: strokeHex, alpha: true) { event in colourEvent(event) { .stroke($0) } }
                SwatchRow(selected: strokeHex, choose: chooseStroke)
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
        .controlSize(.small)
        .accessibilityLabel("Style")
    }

    private var cornersPicker: some View {
        Picker("Corners", selection: cornerBinding) {
            Text("Square").tag(Optional(false))
            Text("Rounded").tag(Optional(true))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .accessibilityLabel("Corners")
    }

    private var opacitySection: some View {
        InspectorRow(title: "Opacity") {
            Slider(value: $opacityDraft, in: 0...100, onEditingChanged: opacityEditingChanged)
                .controlSize(.small)
                .accessibilityLabel("Opacity")
                .accessibilityValue(opacityText)
            Text(opacityText)
                .font(Inspector.valueFont)
                .monospacedDigit()
                .frame(minWidth: OrionSpacing.xl, alignment: .trailing)
                .accessibilityHidden(true)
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
        .padding(.horizontal, OrionSpacing.xxs)
        .padding(.vertical, OrionSpacing.xxs)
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
        remember(change)
    }

    /// A picker drag is one undo step through the board's drag path. Typed values and presets are one step each.
    private func colourEvent(_ event: ColourPickerEvent, change: (String) -> BoardStyleChange) {
        switch event {
        case .began:
            draggedColour = nil
            store.beginChange()
        case .changed(let hex):
            let next = change(hex)
            draggedColour = next
            let selection = store.selection
            let ids = store.ids
            store.applyLive { BoardEditing.apply(next, to: selection, in: &$0, ids: ids, measureText: BoardTextLayout.size(of:)) }
        case .ended:
            store.endChange()
            if let draggedColour { remember(draggedColour) }
            draggedColour = nil
        case .committed(let hex):
            apply(change(hex))
        case .closed:
            break
        }
    }

    /// New shapes start with the last style chosen.
    private func remember(_ change: BoardStyleChange) {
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

    /// One undo step, through the same move the arrow keys use. Ignored once another element is selected.
    private func moveTo(_ id: String, x: Double? = nil, y: Double? = nil) {
        guard let geometry = model.geometry, geometry.id == id, geometry.movable else { return }
        let delta = CGSize(width: x.map { $0 - geometry.box.minX } ?? 0, height: y.map { $0 - geometry.box.minY } ?? 0)
        let selection = store.selection
        let ids = store.ids
        store.edit { BoardEditing.move(selection, by: delta, in: &$0, ids: ids) }
    }

    /// One undo step, through the same resize the handles use. Keeps the top-left corner.
    private func resize(_ id: String, width: Double? = nil, height: Double? = nil) {
        guard let geometry = model.geometry, geometry.id == id, geometry.resizable else { return }
        let box = geometry.box
        let target = CGRect(x: box.minX, y: box.minY, width: max(1, width ?? box.width), height: max(1, height ?? box.height))
        guard target.size != box.size else { return }
        let ids = store.ids
        store.edit { BoardEditing.resize(geometry.id, to: target, in: &$0, ids: ids) }
    }
}

private struct WholeStepper: View {
    let title: String
    let range: ClosedRange<Double>
    @Binding var value: Double
    let shown: Bool
    let commit: (Double) -> Void

    var body: some View {
        InspectorRow(title: title) {
            Text(shown ? String(Int(value.rounded())) : " ")
                .font(Inspector.valueFont)
                .monospacedDigit()
                .frame(minWidth: OrionSpacing.lg, alignment: .trailing)
                .inspectorFieldBox()
            Stepper(title, value: Binding(
                get: { value },
                set: { newValue in
                    value = newValue
                    commit(newValue)
                }
            ), in: range, step: 1)
            .labelsHidden()
            .controlSize(.small)
        }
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
                        .fill(InspectorColour.color(hex) ?? Color.clear)
                        .frame(width: OrionSpacing.md, height: OrionSpacing.md)
                        .overlay {
                            RoundedRectangle(cornerRadius: OrionRadius.small)
                                .strokeBorder(border(for: hex), lineWidth: selected == hex ? OrionSize.focusBorder : OrionSize.border)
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
