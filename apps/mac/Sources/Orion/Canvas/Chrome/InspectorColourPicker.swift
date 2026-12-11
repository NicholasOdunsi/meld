import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// An sRGB colour with alpha. Every part is 0...1.
struct PickerRGBA: Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double = 1
}

/// Hue, saturation and brightness. Every part is 0...1.
struct PickerHSB: Equatable {
    var hue: Double
    var saturation: Double
    var brightness: Double
}

/// Hex text in and out, and the HSB maths the picker uses.
enum InspectorColour {
    /// What someone typed: six hex digits (or the three-digit short form), with or without `#`. Alpha is 1.
    static func parseTyped(_ text: String) -> PickerRGBA? {
        var digits = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 3 || digits.count == 6 else { return nil }
        return rgba(fromDigits: digits)
    }

    /// A stored value: `#rgb`, `#rrggbb` or `#rrggbbaa`. Anything else, `transparent` included, is nil.
    static func parseStored(_ value: String?) -> PickerRGBA? {
        guard var digits = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), digits.hasPrefix("#") else { return nil }
        digits.removeFirst()
        guard [3, 6, 8].contains(digits.count) else { return nil }
        return rgba(fromDigits: digits)
    }

    /// Lowercase `#rrggbb`, or `#rrggbbaa` when `withAlpha` is set and the colour is not fully opaque.
    static func hex(_ colour: PickerRGBA, withAlpha: Bool = false) -> String {
        let base = "#" + byte(colour.red) + byte(colour.green) + byte(colour.blue)
        guard withAlpha, byteValue(colour.alpha) < 255 else { return base }
        return base + byte(colour.alpha)
    }

    /// `RRGGBB`, the six digits shown in a field.
    static func digits(_ colour: PickerRGBA) -> String {
        String(hex(colour).dropFirst()).uppercased()
    }

    /// Alpha as a whole percentage.
    static func percent(_ alpha: Double) -> Int {
        Int((min(1, max(0, alpha)) * 100).rounded())
    }

    /// `50` or `50%` becomes 0.5. Nil outside 0...100.
    static func parsePercent(_ text: String) -> Double? {
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasSuffix("%") { clean = String(clean.dropLast()).trimmingCharacters(in: .whitespaces) }
        guard let value = Double(clean), value.isFinite, (0...100).contains(value) else { return nil }
        return value / 100
    }

    static func hsb(from colour: PickerRGBA) -> PickerHSB {
        let r = clamp(colour.red), g = clamp(colour.green), b = clamp(colour.blue)
        let high = max(r, g, b)
        let low = min(r, g, b)
        let delta = high - low
        let saturation = high == 0 ? 0 : delta / high
        guard delta > 0 else { return PickerHSB(hue: 0, saturation: saturation, brightness: high) }
        var hue: Double
        if high == r {
            hue = (g - b) / delta
        } else if high == g {
            hue = (b - r) / delta + 2
        } else {
            hue = (r - g) / delta + 4
        }
        hue /= 6
        if hue < 0 { hue += 1 }
        return PickerHSB(hue: hue, saturation: saturation, brightness: high)
    }

    static func rgb(from hsb: PickerHSB, alpha: Double = 1) -> PickerRGBA {
        let h = clamp(hsb.hue) >= 1 ? 0 : clamp(hsb.hue) * 6
        let s = clamp(hsb.saturation)
        let v = clamp(hsb.brightness)
        let sector = Int(h.rounded(.down)) % 6
        let fraction = h - h.rounded(.down)
        let p = v * (1 - s)
        let q = v * (1 - s * fraction)
        let t = v * (1 - s * (1 - fraction))
        let parts: (Double, Double, Double)
        switch sector {
        case 0: parts = (v, t, p)
        case 1: parts = (q, v, p)
        case 2: parts = (p, v, t)
        case 3: parts = (p, q, v)
        case 4: parts = (t, p, v)
        default: parts = (v, p, q)
        }
        return PickerRGBA(red: parts.0, green: parts.1, blue: parts.2, alpha: clamp(alpha))
    }

    static func color(_ colour: PickerRGBA) -> Color {
        Color(.sRGB, red: colour.red, green: colour.green, blue: colour.blue, opacity: colour.alpha)
    }

    /// A stored or typed value as a SwiftUI colour.
    static func color(_ value: String) -> Color? {
        (parseStored(value) ?? parseTyped(value)).map { color($0) }
    }

    private static func rgba(fromDigits raw: String) -> PickerRGBA? {
        guard raw.allSatisfy(\.isHexDigit) else { return nil }
        let digits = raw.count == 3 ? raw.map { "\($0)\($0)" }.joined() : raw
        guard let value = UInt64(digits, radix: 16) else { return nil }
        let hasAlpha = digits.count == 8
        let shift: UInt64 = hasAlpha ? 8 : 0
        return PickerRGBA(
            red: Double((value >> (16 + shift)) & 0xff) / 255,
            green: Double((value >> (8 + shift)) & 0xff) / 255,
            blue: Double((value >> shift) & 0xff) / 255,
            alpha: hasAlpha ? Double(value & 0xff) / 255 : 1)
    }

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }

    private static func byteValue(_ part: Double) -> Int {
        min(255, max(0, Int((clamp(part) * 255).rounded())))
    }

    private static func byte(_ part: Double) -> String {
        let value = byteValue(part)
        let text = String(value, radix: 16)
        return value < 16 ? "0" + text : text
    }
}

/// How a colour field shows the colour it stores. Board colours are drawn through the board's dark-mode
/// filter (`BoardColor.adapted`), so a board field shows the colour as drawn and stores the colour that the
/// board will draw as what was chosen. Everything else shows what it stores.
enum ColourDisplay: Equatable {
    case asStored
    case board(dark: Bool)

    /// The stored colour as it appears.
    func shown(_ stored: PickerRGBA) -> PickerRGBA {
        guard case .board(let dark) = self, dark else { return stored }
        let drawn = BoardColor.adapted(BoardRGBA(r: stored.red, g: stored.green, b: stored.blue, a: stored.alpha), dark: true)
        return PickerRGBA(red: drawn.r, green: drawn.g, blue: drawn.b, alpha: drawn.a)
    }

    /// A stored value (`#rrggbb` or `#rrggbbaa`) as it appears. Nil when it isn't a colour.
    func shown(storedValue: String?) -> PickerRGBA? {
        InspectorColour.parseStored(storedValue).map(shown)
    }

    /// The hex to store so the colour appears as `shown`: the inverse of `shown(_:)`, rounded to the
    /// stored hex that appears closest. Colours the board can't draw store the nearest one it can.
    func storedHex(forShown shown: PickerRGBA, withAlpha: Bool) -> String {
        guard case .board(let dark) = self, dark else { return InspectorColour.hex(shown, withAlpha: withAlpha) }
        let target = BoardRGBA(r: shown.red, g: shown.green, b: shown.blue, a: shown.alpha)
        let exact = BoardColor.unadapted(target, dark: true)
        let lows = [exact.r, exact.g, exact.b].map { ($0 * 255).rounded(.down) }
        var best = exact
        var bestDistance = Double.infinity
        // Of the eight nearest hex values, keep the one drawn closest to what was chosen.
        for corner in 0..<8 {
            let parts = lows.enumerated().map { index, low in min(255, low + Double((corner >> index) & 1)) / 255 }
            let candidate = BoardRGBA(r: parts[0], g: parts[1], b: parts[2], a: shown.alpha)
            let drawn = BoardColor.adapted(candidate, dark: true)
            let distance = pow(drawn.r - target.r, 2) + pow(drawn.g - target.g, 2) + pow(drawn.b - target.b, 2)
            if distance < bestDistance {
                best = candidate
                bestDistance = distance
            }
        }
        return InspectorColour.hex(PickerRGBA(red: best.r, green: best.g, blue: best.b, alpha: shown.alpha), withAlpha: withAlpha)
    }
}

/// What the picker tells its owner. A drag is `began`, many `changed`, then `ended`, so the owner can make it one undo step.
enum ColourPickerEvent: Equatable {
    case began
    case changed(String)
    case ended
    /// A one-off choice: a typed hex or opacity, or a preset.
    case committed(String)
    case closed
}

/// The picker's sizes, all from Orion tokens.
private enum PickerMetrics {
    static let swatch = OrionSpacing.md
    static let width = Inspector.width - OrionSpacing.md
    static let squareHeight = OrionSpacing.xxl * 3
    static let track = OrionSpacing.sm
    static let knob = OrionSpacing.sm
    static let checker = OrionSpacing.xxs
}

/// The swatch, its hex code, and the opacity when the colour keeps alpha. The swatch opens the picker.
struct InspectorColourField: View {
    let title: String
    /// The stored colour. Nil when there is none, or the selection disagrees.
    let value: String?
    /// Shown in place of a hex code when there is no colour, such as a fill of None.
    var emptyLabel: String = "Mixed"
    /// Draw the crossed swatch for "no colour".
    var isNone = false
    /// The colour keeps an alpha, written as `#rrggbbaa`.
    var alpha = false
    var enabled = true
    var presets: [String] = BoardPalette.swatches
    /// Board colours show as the board draws them.
    var display: ColourDisplay = .asStored
    let onEvent: (ColourPickerEvent) -> Void
    @FocusState private var hexFocused: Bool

    private var parsed: PickerRGBA? { InspectorColour.parseStored(value) }

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            ColourSwatchButton(title: title, value: value, isNone: isNone, alpha: alpha, enabled: enabled,
                               presets: presets, display: display, onEvent: onEvent)
            ColourHexInput(title: "\(title) hex", colour: parsed.map(display.shown), placeholder: emptyLabel,
                           enabled: enabled, focused: $hexFocused) { typed in
                let shownAlpha = PickerRGBA(red: typed.red, green: typed.green, blue: typed.blue, alpha: parsed?.alpha ?? 1)
                commit(display.storedHex(forShown: shownAlpha, withAlpha: alpha))
            }
            if alpha, let parsed {
                ColourPercentInput(title: "\(title) opacity", alpha: parsed.alpha, enabled: enabled) { next in
                    // Opacity doesn't change the hue, so the stored colour keeps its own digits.
                    commit(InspectorColour.hex(PickerRGBA(red: parsed.red, green: parsed.green, blue: parsed.blue, alpha: next), withAlpha: alpha))
                }
            }
        }
        .inspectorFieldBox(onTap: { focusInspectorField($hexFocused, selectAll: true) })
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }

    private func commit(_ next: String) {
        guard next != value?.lowercased() else { return }
        onEvent(.committed(next))
    }
}

/// A rounded square of the colour over a checkerboard. Clicking it opens the picker.
struct ColourSwatchButton: View {
    let title: String
    let value: String?
    var isNone = false
    var alpha = false
    var enabled = true
    var presets: [String] = BoardPalette.swatches
    var display: ColourDisplay = .asStored
    let onEvent: (ColourPickerEvent) -> Void
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            ColourSwatch(colour: display.shown(storedValue: value), isNone: isNone)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
        .accessibilityValue(value.map { display.shown(storedValue: $0).map(InspectorColour.digits) ?? $0 } ?? "")
        .help(title)
        .popover(isPresented: $open, arrowEdge: .leading) {
            ColourPickerPanel(title: title, value: value, alpha: alpha, presets: presets, display: display, onEvent: onEvent)
        }
        .onChange(of: open) { _, isOpen in if !isOpen { onEvent(.closed) } }
    }
}

/// The swatch on its own. Nil with `isNone` draws a line across, nil alone draws it empty.
struct ColourSwatch: View {
    let colour: PickerRGBA?
    var isNone = false
    var size = PickerMetrics.swatch
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: OrionRadius.small / 2)
        ZStack {
            if let colour {
                Checkerboard()
                shape.fill(InspectorColour.color(colour))
            } else {
                shape.fill(OrionColorRole.surface.resolve(in: scheme))
                if isNone {
                    Path { path in
                        path.move(to: CGPoint(x: size, y: 0))
                        path.addLine(to: CGPoint(x: 0, y: size))
                    }
                    .stroke(OrionColorRole.danger.resolve(in: scheme), lineWidth: OrionSize.border)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: OrionSize.border) }
        .accessibilityHidden(true)
    }
}

/// Grey and white squares behind see-through colours.
private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell = PickerMetrics.checker
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(OrionColorRole.canvas.resolve(in: .light)))
            let dark = OrionColorRole.border.resolve(in: .light)
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var column = row % 2
                var x = CGFloat(column) * cell
                while x < size.width {
                    context.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(dark))
                    column += 2
                    x += cell * 2
                }
                row += 1
                y += cell
            }
        }
        .accessibilityHidden(true)
    }
}

/// Six hex digits. Return or blur commits, anything that isn't a colour puts the field back.
/// A click anywhere in the field selects the digits.
struct ColourHexInput: View {
    let title: String
    let colour: PickerRGBA?
    var placeholder = ""
    var enabled = true
    var focused: FocusState<Bool>.Binding
    let commit: (PickerRGBA) -> Void
    @State private var draft = ""
    @State private var base = ""
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            // No colour shows only the placeholder, such as None.
            if colour != nil || focused.wrappedValue || !draft.isEmpty {
                Text("#")
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            TextField(title, text: $draft, prompt: Text(placeholder))
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused(focused)
                .onSubmit(submit)
                .accessibilityLabel(title)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .font(Inspector.valueFont)
        .monospacedDigit()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .inspectorFieldTap(focused, selectAll: true)
        .onChange(of: shown, initial: true) { _, text in
            if !focused.wrappedValue || draft == base { draft = text }
            base = text
        }
        .onChange(of: focused.wrappedValue) { _, isFocused in if !isFocused { submit() } }
    }

    private var shown: String { colour.map(InspectorColour.digits) ?? "" }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, text.uppercased() != base, let typed = InspectorColour.parseTyped(text) else {
            draft = shown
            base = shown
            return
        }
        draft = InspectorColour.digits(typed)
        commit(typed)
    }
}

/// Opacity as a whole percentage. Return or blur commits.
struct ColourPercentInput: View {
    let title: String
    let alpha: Double
    var enabled = true
    let commit: (Double) -> Void
    @State private var draft = ""
    @State private var base = ""
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            TextField(title, text: $draft)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit(submit)
                .accessibilityLabel(title)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            Text("%")
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
        .font(Inspector.valueFont)
        .monospacedDigit()
        .frame(maxHeight: .infinity)
        .frame(width: OrionSpacing.xl + OrionSpacing.xs)
        .inspectorFieldTap($focused, selectAll: true)
        .onChange(of: shown, initial: true) { _, text in
            if !focused || draft == base { draft = text }
            base = text
        }
        .onChange(of: focused) { _, isFocused in if !isFocused { submit() } }
    }

    private var shown: String { String(InspectorColour.percent(alpha)) }

    private func submit() {
        guard enabled, draft.trimmingCharacters(in: .whitespaces) != base, let next = InspectorColour.parsePercent(draft) else {
            draft = shown
            base = shown
            return
        }
        commit(next)
    }
}

/// The popover: saturation and brightness square, hue, alpha, hex, and the presets.
/// Everything on it is the colour as it appears (`display`); what it sends is the colour to store.
struct ColourPickerPanel: View {
    let title: String
    /// The stored colour.
    let value: String?
    var alpha = false
    var presets: [String] = BoardPalette.swatches
    var display: ColourDisplay = .asStored
    let onEvent: (ColourPickerEvent) -> Void
    @State private var hsb = PickerHSB(hue: 0, saturation: 0, brightness: 1)
    @State private var opacity = 1.0
    @State private var dragging = false
    @State private var lastSent: String?
    @FocusState private var hexFocused: Bool
    @Environment(\.colorScheme) private var scheme

    /// The colour as it appears.
    private var current: PickerRGBA { InspectorColour.rgb(from: hsb, alpha: alpha ? opacity : 1) }
    /// What to store so the board draws `current`.
    private var currentHex: String { display.storedHex(forShown: current, withAlpha: alpha) }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.sm) {
            saturationSquare
            hueTrack
            if alpha { alphaTrack }
            HStack(spacing: OrionSpacing.xs) {
                ColourSwatch(colour: current)
                ColourHexInput(title: "\(title) hex", colour: current, focused: $hexFocused) { typed in
                    choose(PickerRGBA(red: typed.red, green: typed.green, blue: typed.blue, alpha: alpha ? opacity : 1))
                }
                if alpha {
                    ColourPercentInput(title: "\(title) opacity", alpha: opacity) { next in
                        choose(PickerRGBA(red: current.red, green: current.green, blue: current.blue, alpha: next))
                    }
                }
            }
            .inspectorFieldBox(onTap: { focusInspectorField($hexFocused, selectAll: true) })
            if !presets.isEmpty { presetRow }
        }
        .padding(OrionSpacing.sm)
        .frame(width: PickerMetrics.width + OrionSpacing.sm * 2)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .onChange(of: value, initial: true) { _, newValue in sync(newValue) }
        .onDisappear { finishDrag() }
    }

    private var saturationSquare: some View {
        let width = PickerMetrics.width
        let height = PickerMetrics.squareHeight
        return ZStack(alignment: .topLeading) {
            ZStack {
                Rectangle().fill(InspectorColour.color(InspectorColour.rgb(from: PickerHSB(hue: hsb.hue, saturation: 1, brightness: 1))))
                LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
            }
            .clipShape(.rect(cornerRadius: OrionRadius.small))
            // Not clipped, so the knob stays whole at the edges.
            PickerKnob(fill: InspectorColour.color(InspectorColour.rgb(from: hsb)))
                .position(x: hsb.saturation * width, y: (1 - hsb.brightness) * height)
        }
        .frame(width: width, height: height)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            move(PickerHSB(hue: hsb.hue,
                           saturation: min(1, max(0, drag.location.x / width)),
                           brightness: 1 - min(1, max(0, drag.location.y / height))))
        }.onEnded { _ in finishDrag() })
        .accessibilityElement()
        .accessibilityLabel("Saturation and brightness")
        .accessibilityValue("\(InspectorColour.percent(hsb.saturation))%, \(InspectorColour.percent(hsb.brightness))%")
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? 0.05 : -0.05
            step(PickerHSB(hue: hsb.hue, saturation: hsb.saturation, brightness: min(1, max(0, hsb.brightness + delta))))
        }
    }

    private var hueTrack: some View {
        let stops = stride(from: 0.0, through: 1.0, by: 1.0 / 6).map {
            InspectorColour.color(InspectorColour.rgb(from: PickerHSB(hue: $0 >= 1 ? 0 : $0, saturation: 1, brightness: 1)))
        }
        return PickerTrack(position: hsb.hue, label: "Hue", value: "\(Int((hsb.hue * 360).rounded()))°",
                           knobFill: InspectorColour.color(InspectorColour.rgb(from: PickerHSB(hue: hsb.hue, saturation: 1, brightness: 1)))) {
            LinearGradient(colors: stops, startPoint: .leading, endPoint: .trailing)
        } onDrag: { fraction in
            move(PickerHSB(hue: min(fraction, 0.999), saturation: hsb.saturation, brightness: hsb.brightness))
        } onEnd: {
            finishDrag()
        } onStep: { delta in
            step(PickerHSB(hue: min(0.999, max(0, hsb.hue + delta)), saturation: hsb.saturation, brightness: hsb.brightness))
        }
    }

    private var alphaTrack: some View {
        let solid = InspectorColour.rgb(from: hsb)
        return PickerTrack(position: opacity, label: "Opacity", value: "\(InspectorColour.percent(opacity))%",
                           knobFill: InspectorColour.color(current)) {
            ZStack {
                Checkerboard()
                LinearGradient(colors: [InspectorColour.color(PickerRGBA(red: solid.red, green: solid.green, blue: solid.blue, alpha: 0)),
                                        InspectorColour.color(solid)],
                               startPoint: .leading, endPoint: .trailing)
            }
        } onDrag: { fraction in
            moveOpacity(fraction)
        } onEnd: {
            finishDrag()
        } onStep: { delta in
            opacity = min(1, max(0, opacity + delta))
            send(.committed(currentHex))
        }
    }

    private var presetRow: some View {
        HStack(spacing: OrionSpacing.xxs) {
            ForEach(presets, id: \.self) { preset in
                Button { choosePreset(preset) } label: {
                    ColourSwatch(colour: display.shown(storedValue: preset))
                        .overlay {
                            if preset == display.storedHex(forShown: current, withAlpha: false) {
                                RoundedRectangle(cornerRadius: OrionRadius.small / 2)
                                    .strokeBorder(OrionColorRole.textPrimary.resolve(in: scheme), lineWidth: OrionSize.focusBorder)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(display.shown(storedValue: preset).map(InspectorColour.digits) ?? preset)
            }
        }
    }

    /// One point of a drag. The first one opens the undo step.
    private func move(_ next: PickerHSB) {
        if !dragging {
            dragging = true
            onEvent(.began)
        }
        hsb = next
        send(.changed(currentHex))
    }

    private func moveOpacity(_ fraction: Double) {
        if !dragging {
            dragging = true
            onEvent(.began)
        }
        opacity = min(1, max(0, fraction))
        send(.changed(currentHex))
    }

    private func finishDrag() {
        guard dragging else { return }
        dragging = false
        onEvent(.ended)
    }

    /// A keyboard step: one change on its own.
    private func step(_ next: PickerHSB) {
        hsb = next
        send(.committed(currentHex))
    }

    /// `colour` is as it should appear.
    private func choose(_ colour: PickerRGBA) {
        hsb = InspectorColour.hsb(from: colour)
        opacity = colour.alpha
        send(.committed(display.storedHex(forShown: colour, withAlpha: alpha)))
    }

    /// A preset is a stored colour, so it is stored as it is and shown as it appears.
    private func choosePreset(_ preset: String) {
        guard let stored = InspectorColour.parseStored(preset) else { return }
        hsb = InspectorColour.hsb(from: display.shown(stored))
        opacity = stored.alpha
        send(.committed(InspectorColour.hex(stored, withAlpha: alpha)))
    }

    /// Skips repeats so a still pointer sends nothing.
    private func send(_ event: ColourPickerEvent) {
        switch event {
        case .changed(let hex), .committed(let hex):
            guard hex != lastSent else { return }
            lastSent = hex
        default:
            break
        }
        onEvent(event)
    }

    /// Follows the stored colour unless the picker already shows it, so hue survives grey and black.
    private func sync(_ stored: String?) {
        guard !dragging else { return }
        let normalized = stored?.lowercased()
        lastSent = normalized
        guard let storedColour = InspectorColour.parseStored(stored), normalized != currentHex else { return }
        let colour = display.shown(storedColour)
        let next = InspectorColour.hsb(from: colour)
        // Black and greys carry no hue. Keep the one on screen.
        hsb = next.saturation == 0 || next.brightness == 0 ? PickerHSB(hue: hsb.hue, saturation: next.saturation, brightness: next.brightness) : next
        opacity = alpha ? colour.alpha : 1
    }
}

/// A slider track the picker draws itself: a gradient, a knob, and keyboard steps.
private struct PickerTrack<Fill: View>: View {
    let position: Double
    let label: String
    let value: String
    let knobFill: Color
    @ViewBuilder var fill: () -> Fill
    let onDrag: (Double) -> Void
    let onEnd: () -> Void
    let onStep: (Double) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let width = PickerMetrics.width
        let height = PickerMetrics.track
        ZStack(alignment: .leading) {
            fill()
                .clipShape(.capsule)
                .overlay { Capsule().strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: OrionSize.border) }
            PickerKnob(fill: knobFill)
                .position(x: knobX(width: width), y: height / 2)
        }
        .frame(width: width, height: height)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            onDrag(min(1, max(0, drag.location.x / width)))
        }.onEnded { _ in onEnd() })
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in onStep(direction == .increment ? 0.02 : -0.02) }
    }

    /// The knob stays inside the track at both ends.
    private func knobX(width: CGFloat) -> CGFloat {
        let half = PickerMetrics.knob / 2
        return half + CGFloat(min(1, max(0, position))) * (width - PickerMetrics.knob)
    }
}

private struct PickerKnob: View {
    let fill: Color

    var body: some View {
        Circle()
            .fill(fill)
            .frame(width: PickerMetrics.knob, height: PickerMetrics.knob)
            .overlay { Circle().strokeBorder(.white, lineWidth: OrionSize.focusBorder) }
            .shadow(color: .black.opacity(0.35), radius: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
