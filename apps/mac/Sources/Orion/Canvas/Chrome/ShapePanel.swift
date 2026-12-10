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
    /// 0 is square. See `BoardCorners`.
    let cornerRadius: Double?
    let opacity: Double?
    let fontSize: Double?
    /// Excalidraw's font family number. See `BoardFont`.
    let fontFamily: Int?
    let textAlign: String?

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
        cornerRadius = agreed(applicable.filter { $0.kind == .rectangle }.map(BoardCorners.radius(of:)))
        opacity = agreed(applicable.map(\.opacity))
        let texts = applicable.filter { $0.kind == .text }
        fontSize = agreed(texts.map(\.fontSize))
        fontFamily = agreed(texts.map(\.fontFamily))
        textAlign = agreed(texts.map(\.textAlign))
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
    /// The change a number-field drag last sent, kept as the default for new shapes when the drag ends.
    @State private var scrubbedChange: BoardStyleChange?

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
    }

    /// Colours show as the board draws them in this appearance.
    private var colourDisplay: ColourDisplay { .board(dark: scheme == .dark) }

    /// Text alone has a colour, not a stroke: no weight or style.
    private var colourOnly: Bool { model.controls.stroke && !model.controls.thickness && !model.controls.style }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let geometry = model.geometry {
                InspectorSection(title: "Position") { positionFields(geometry) }
                InspectorSection(title: "Size") { sizeFields(geometry) }
            }
            if model.controls.fontSize {
                InspectorSection(title: "Typography") { typographySection }
            }
            if model.controls.fill {
                InspectorSection(title: "Fill") { noneButton } content: { fillSection }
            }
            if colourOnly {
                InspectorSection(title: "Color") { colourField(title: "Color") }
            } else if model.controls.stroke || model.controls.thickness || model.controls.style {
                InspectorSection(title: "Stroke") { strokeSection }
            }
            if model.controls.opacity || model.controls.corners {
                InspectorSection(title: "Appearance") { appearanceSection }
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
            InspectorNumberField(label: "X", title: "X position", value: geometry.box.minX, enabled: geometry.movable,
                                 scrub: { scrubGeometry($0) { moveTo(geometry.id, x: $0, live: true) } },
                                 commit: { moveTo(geometry.id, x: $0) })
            InspectorNumberField(label: "Y", title: "Y position", value: geometry.box.minY, enabled: geometry.movable,
                                 scrub: { scrubGeometry($0) { moveTo(geometry.id, y: $0, live: true) } },
                                 commit: { moveTo(geometry.id, y: $0) })
        }
        .id(geometry.id)
    }

    private func sizeFields(_ geometry: ShapePanelGeometry) -> some View {
        HStack(spacing: OrionSpacing.xs) {
            InspectorNumberField(label: "W", title: "Width", value: geometry.box.width, enabled: geometry.resizable,
                                 scrub: { scrubGeometry($0) { resize(geometry.id, width: $0, live: true) } },
                                 commit: { resize(geometry.id, width: $0) })
            InspectorNumberField(label: "H", title: "Height", value: geometry.box.height, enabled: geometry.resizable,
                                 scrub: { scrubGeometry($0) { resize(geometry.id, height: $0, live: true) } },
                                 commit: { resize(geometry.id, height: $0) })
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
        InspectorColourField(title: "Fill", value: fillHex, emptyLabel: fillIsNone ? "None" : "Mixed",
                             isNone: fillIsNone, alpha: true, display: colourDisplay) { event in colourEvent(event) { .fill($0) } }
    }

    /// The stroke colour, which is also a text element's colour.
    private func colourField(title: String) -> some View {
        InspectorColourField(title: title, value: strokeHex, alpha: true, display: colourDisplay) { event in
            colourEvent(event) { .stroke($0) }
        }
    }

    private var strokeSection: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            if model.controls.stroke { colourField(title: "Stroke") }
            if model.controls.thickness || model.controls.style {
                HStack(spacing: OrionSpacing.xs) {
                    if model.controls.thickness { weightField } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                    if model.controls.style { styleMenu } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
            }
        }
    }

    private var weightField: some View {
        InspectorNumberField(label: "Weight", icon: .strokeWeight, title: "Stroke weight", value: model.strokeWidth,
                             rules: Self.thicknessRules,
                             scrub: { scrubStyle($0) { .strokeWidth($0) } }, commit: { apply(.strokeWidth($0)) })
            .help("Weight")
    }

    private var styleMenu: some View {
        InspectorMenuField(title: "Style", options: Self.strokeStyles, selection: model.strokeStyle,
                           name: Self.strokeStyleName) { style in
            guard style != model.strokeStyle else { return }
            apply(.strokeStyle(style))
        }
    }

    private static let strokeStyles = ["solid", "dashed", "dotted"]

    private static func strokeStyleName(_ style: String) -> String {
        switch style {
        case "dashed": "Dashed"
        case "dotted": "Dotted"
        default: "Solid"
        }
    }

    /// Font, then size and alignment side by side. Font and size refit the text box.
    private var typographySection: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            InspectorMenuField(title: "Font", options: BoardFont.allCases.map(\.rawValue), selection: model.fontFamily,
                               name: { BoardFont(rawValue: $0)?.name ?? "" }, otherName: otherFontName) { family in
                guard family != model.fontFamily else { return }
                apply(.fontFamily(family))
            }
            HStack(spacing: OrionSpacing.xs) {
                InspectorNumberField(label: "Size", icon: .textT, title: "Font size", value: model.fontSize, rules: Self.fontSizeRules,
                                     scrub: { scrubStyle($0) { .fontSize($0) } }, commit: { apply(.fontSize($0)) })
                    .help("Size")
                InspectorIconChoice(title: "Align", options: Self.alignments, selection: model.textAlign,
                                    icon: Self.alignmentIcon, name: Self.alignmentName) { align in
                    apply(.textAlign(align))
                }
            }
        }
    }

    /// A family the website offers but the panel doesn't (such as Excalidraw's hand-drawn default) is
    /// named by the look the Mac draws it in. Choosing a font from the menu replaces it.
    private var otherFontName: String? {
        model.fontFamily.map { BoardTextLayout.isMonospaced($0) ? BoardFont.mono.name : BoardFont.sans.name }
    }

    private static let alignments = ["left", "center", "right"]

    private static func alignmentIcon(_ align: String) -> OrionIcon {
        switch align {
        case "center": .textAlignCenter
        case "right": .textAlignRight
        default: .textAlignLeft
        }
    }

    private static func alignmentName(_ align: String) -> String {
        switch align {
        case "center": "Align centre"
        case "right": "Align right"
        default: "Align left"
        }
    }

    /// Opacity and, for rectangles, corner radius, side by side under small captions.
    private var appearanceSection: some View {
        HStack(alignment: .top, spacing: OrionSpacing.xs) {
            InspectorCaptioned(caption: "Opacity") {
                InspectorNumberField(label: "Opacity", icon: .dropHalf, title: "Opacity", value: model.opacity, rules: Self.opacityRules,
                                     enabled: model.controls.opacity,
                                     scrub: { scrubStyle($0) { .opacity($0) } }, commit: { apply(.opacity($0)) })
            }
            if model.controls.corners {
                InspectorCaptioned(caption: "Radius") {
                    InspectorNumberField(label: "Radius", icon: .cornerRadius, title: "Corner radius", value: model.cornerRadius,
                                         rules: Self.cornerRules,
                                         scrub: { scrubStyle($0) { .cornerRadius($0) } }, commit: { apply(.cornerRadius($0)) })
                }
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
            }
        }
    }

    private static let fontSizeRules = InspectorNumberRules(range: 8...200)
    /// Eight steps over about eighty points of drag.
    private static let thicknessRules = InspectorNumberRules(range: 1...8, unitsPerPoint: 0.1)
    private static let cornerRules = InspectorNumberRules(range: 0...BoardCorners.maxRadius)
    private static let opacityRules = InspectorNumberRules(range: 0...100, suffix: "%")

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

    private func clearFill() { apply(.fill(nil)) }

    private func apply(_ change: BoardStyleChange) {
        let selection = store.selection
        let ids = store.ids
        store.edit { BoardEditing.apply(change, to: selection, in: &$0, ids: ids, measureText: BoardTextLayout.size(of:)) }
        remember(change)
    }

    private func applyLive(_ change: BoardStyleChange) {
        let selection = store.selection
        let ids = store.ids
        store.applyLive { BoardEditing.apply(change, to: selection, in: &$0, ids: ids, measureText: BoardTextLayout.size(of:)) }
    }

    /// A drag on a number field's handle is one undo step, through the same board drag path as the colour picker.
    private func scrubStyle(_ phase: InspectorScrub, change: (Double) -> BoardStyleChange) {
        switch phase {
        case .began:
            scrubbedChange = nil
            store.beginChange()
        case .changed(let value):
            let next = change(value)
            scrubbedChange = next
            applyLive(next)
        case .ended:
            store.endChange()
            if let scrubbedChange { remember(scrubbedChange) }
            scrubbedChange = nil
        }
    }

    /// The same, for the position and size fields.
    private func scrubGeometry(_ phase: InspectorScrub, change: (Double) -> Void) {
        switch phase {
        case .began: store.beginChange()
        case .changed(let value): change(value)
        case .ended: store.endChange()
        }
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
            applyLive(next)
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
        case .cornerRadius(let radius):
            store.style.rounded = radius > 0
            if radius > 0 { store.style.cornerRadius = BoardCorners.clamped(radius) }
        case .opacity(let opacity): store.style.opacity = min(100, max(0, opacity))
        case .fontSize(let size): store.style.fontSize = min(200, max(8, size))
        case .fontFamily(let family): if BoardFont(rawValue: family) != nil { store.style.fontFamily = family }
        case .textAlign(let align): if Self.alignments.contains(align) { store.style.textAlign = align }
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
    /// While a drag is open (`live`), the move joins that change instead of making its own.
    private func moveTo(_ id: String, x: Double? = nil, y: Double? = nil, live: Bool = false) {
        guard let geometry = model.geometry, geometry.id == id, geometry.movable else { return }
        let delta = CGSize(width: x.map { $0 - geometry.box.minX } ?? 0, height: y.map { $0 - geometry.box.minY } ?? 0)
        let selection = store.selection
        let ids = store.ids
        let move: (inout [BoardElement]) -> Void = { BoardEditing.move(selection, by: delta, in: &$0, ids: ids) }
        if live { store.applyLive(move) } else { store.edit(move) }
    }

    /// One undo step, through the same resize the handles use. Keeps the top-left corner.
    private func resize(_ id: String, width: Double? = nil, height: Double? = nil, live: Bool = false) {
        guard let geometry = model.geometry, geometry.id == id, geometry.resizable else { return }
        let box = geometry.box
        let target = CGRect(x: box.minX, y: box.minY, width: max(1, width ?? box.width), height: max(1, height ?? box.height))
        guard target.size != box.size else { return }
        let ids = store.ids
        let resize: (inout [BoardElement]) -> Void = { BoardEditing.resize(geometry.id, to: target, in: &$0, ids: ids) }
        if live { store.applyLive(resize) } else { store.edit(resize) }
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
