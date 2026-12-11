import AppKit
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
    /// The small label above a half-width field, such as Opacity.
    @MainActor static var captionFont: Font { OrionFont.ui(size: 11) }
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

/// A small caption above a field, as design tools label their half-width fields.
struct InspectorCaptioned<Content: View>: View {
    let caption: String
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            Text(caption)
                .font(Inspector.captionFont)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .lineLimit(1)
                .accessibilityHidden(true)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A dropdown in a field box: an optional leading icon, the current choice, and a chevron.
/// A ticked menu item marks the current choice. Nil `selection` (a mixed selection) shows "Mixed".
struct InspectorMenuField<Option: Hashable>: View {
    let title: String
    var icon: OrionIcon?
    let options: [Option]
    let selection: Option?
    let name: (Option) -> String
    /// What to show when `selection` is not one of `options`, such as a font only the website offers.
    var otherName: String?
    let choose: (Option) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Toggle(name(option), isOn: Binding(get: { selection == option }, set: { _ in choose(option) }))
            }
        } label: {
            HStack(spacing: OrionSpacing.xxs) {
                if let icon {
                    OrionIconView(icon)
                        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                }
                Text(shown)
                    .font(Inspector.valueFont)
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                    .lineLimit(1)
                Spacer(minLength: 0)
                OrionIconView(.caretDown)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .scaleEffect(0.75)
            }
            .inspectorFieldBox()
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(title)
        .accessibilityValue(shown)
    }

    private var shown: String {
        if let selection, options.contains(selection) { return name(selection) }
        return selection == nil ? "Mixed" : (otherName ?? "Mixed")
    }
}

/// A row of icon buttons in one field box, one of which is chosen, such as text alignment.
struct InspectorIconChoice<Option: Hashable>: View {
    let title: String
    let options: [Option]
    let selection: Option?
    let icon: (Option) -> OrionIcon
    let name: (Option) -> String
    let choose: (Option) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let chosen = option == selection
                Button { if !chosen { choose(option) } } label: {
                    Label {
                        Text(name(option))
                    } icon: {
                        OrionIconView(icon(option))
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle((chosen ? OrionColorRole.textPrimary : OrionColorRole.textSecondary).resolve(in: scheme))
                    .frame(maxWidth: .infinity, minHeight: Inspector.fieldHeight - OrionSpacing.xxs)
                    .background(chosen ? OrionColorRole.surface.resolve(in: scheme) : Color.clear,
                                in: .rect(cornerRadius: OrionRadius.small - OrionSpacing.xxs / 2))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(name(option))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .padding(OrionSpacing.xxs / 2)
        .frame(maxWidth: .infinity, minHeight: Inspector.fieldHeight)
        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// The filled box every compact field sits in. A focused field gets the focus ring.
/// `onTap` is a click that missed the controls inside, such as the padding around a number.
struct InspectorFieldBox: ViewModifier {
    var focused = false
    var onTap: (() -> Void)?
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, OrionSpacing.xs)
            .frame(minHeight: Inspector.fieldHeight)
            .background { fill }
            .overlay {
                RoundedRectangle(cornerRadius: OrionRadius.small)
                    .strokeBorder(focused ? OrionColorRole.focus.resolve(in: scheme) : Color.clear, lineWidth: OrionSize.border)
                    .allowsHitTesting(false)
            }
    }

    @ViewBuilder
    private var fill: some View {
        let colour = OrionColorRole.surfaceStrong.resolve(in: scheme)
        if let onTap {
            RoundedRectangle(cornerRadius: OrionRadius.small)
                .fill(colour)
                .contentShape(.rect)
                .onTapGesture(perform: onTap)
        } else {
            RoundedRectangle(cornerRadius: OrionRadius.small)
                .fill(colour)
        }
    }
}

extension View {
    func inspectorFieldBox(focused: Bool = false, onTap: (() -> Void)? = nil) -> some View {
        modifier(InspectorFieldBox(focused: focused, onTap: onTap))
    }

    /// Clicks on the empty part of a text box focus it. While it is idle the target sits in front of the
    /// text; once focused, clicks pass through to the text field so the cursor can move.
    func inspectorFieldTap(_ focused: FocusState<Bool>.Binding, selectAll: Bool) -> some View {
        modifier(InspectorFieldTap(focused: focused, selectAll: selectAll))
    }
}

/// A click in an inspector text box. Selects the whole value when `selectAll` is set and the field was
/// already focused; a new focus selects from `InspectorFieldTap` once the field editor exists.
@MainActor
func focusInspectorField(_ focused: FocusState<Bool>.Binding, selectAll: Bool) {
    if focused.wrappedValue {
        guard selectAll else { return }
        selectInspectorFieldText { focused.wrappedValue }
    } else {
        focused.wrappedValue = true
    }
}

/// Selects the whole value in the focused text field. Focus moves on this turn; the field editor is ready
/// on the next, and sometimes the one after that.
@MainActor
func selectInspectorFieldText(while stillFocused: @escaping @MainActor () -> Bool) {
    Task { @MainActor in
        guard stillFocused() else { return }
        if !selectInspectorFieldTextNow() {
            Task { @MainActor in
                guard stillFocused() else { return }
                _ = selectInspectorFieldTextNow()
            }
        }
    }
}

@MainActor
private func selectInspectorFieldTextNow() -> Bool {
    let responder = NSApp.keyWindow?.firstResponder
    if let editor = responder as? NSText {
        editor.selectAll(nil)
        return true
    }
    if let field = responder as? NSTextField {
        if let editor = field.currentEditor() {
            editor.selectAll(nil)
        } else {
            field.selectText(nil)
        }
        return true
    }
    return false
}

/// The hit target for an inspector text box. See `inspectorFieldTap`.
private struct InspectorFieldTap: ViewModifier {
    var focused: FocusState<Bool>.Binding
    var selectAll: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                Color.clear
                    .contentShape(.rect)
                    .allowsHitTesting(!focused.wrappedValue)
                    .onTapGesture { focused.wrappedValue = true }
            }
            .onChange(of: focused.wrappedValue) { _, isFocused in
                guard isFocused, selectAll else { return }
                selectInspectorFieldText { focused.wrappedValue }
            }
    }
}

/// The rules a number field follows: its limits, how far an arrow key or a drag moves it, and its suffix.
/// Pure, so the value logic is tested without a view.
struct InspectorNumberRules: Equatable {
    /// Nil means no limits, as for a position.
    var range: ClosedRange<Double>?
    /// One arrow-key press.
    var step = 1.0
    /// One arrow-key press with Shift held, and the multiplier for a scrub with Shift held.
    var bigStep = 10.0
    /// How much the value changes for each point dragged on the handle.
    var unitsPerPoint = 1.0
    /// Shown after the number and accepted when typed, such as "%".
    var suffix = ""

    func clamp(_ value: Double) -> Double {
        guard let range else { return value }
        return min(range.upperBound, max(range.lowerBound, value))
    }

    /// One arrow-key press from `value`: whole numbers, kept inside the range.
    func stepped(_ value: Double, up: Bool, big: Bool) -> Double {
        clamp(value.rounded() + (up ? 1 : -1) * (big ? bigStep : step))
    }

    /// A drag of `points` (right is positive) from `start`: whole numbers, kept inside the range.
    /// Holding Shift multiplies the speed by `bigStep`.
    func scrubbed(from start: Double, by points: Double, big: Bool) -> Double {
        guard points.isFinite else { return clamp(start) }
        return clamp((start + points * unitsPerPoint * (big ? bigStep : 1)).rounded())
    }

    /// What was typed, as a number. The suffix and spaces are ignored. Nil when it is not a finite number.
    func parse(_ text: String) -> Double? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !suffix.isEmpty, trimmed.hasSuffix(suffix) {
            trimmed = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let number = Double(trimmed), number.isFinite else { return nil }
        return number
    }

    /// The number as shown in the field, without the suffix.
    func display(_ value: Double) -> String {
        let rounded = value.rounded()
        guard rounded.isFinite, abs(rounded) < 1e15 else { return "" }
        return String(Int(rounded))
    }
}

/// What a drag on a number field's handle is doing. One drag is one undo step: the owner opens a change on
/// `.began`, applies each `.changed` live, and closes the change on `.ended`.
enum InspectorScrub: Equatable {
    case began
    case changed(Double)
    case ended
}

/// A compact number field: a handle on the left, the number on the right. Dragging the handle left or right
/// changes the number, Up and Down step it (Shift steps by 10), and typing commits once on Return or blur.
/// A click anywhere in the rounded box, other than the handle, focuses the number and selects it.
/// With an icon for its handle, the number sits next to the icon, as in a design tool's half-width fields.
struct InspectorNumberField: View {
    /// The handle's text, such as X or Thickness. An icon replaces it when given.
    let label: String
    var icon: OrionIcon?
    let title: String
    /// Nil when a selection disagrees. The field is then blank until something is typed.
    let value: Double?
    var rules = InspectorNumberRules()
    var enabled = true
    /// Without it the handle is a plain label and does not scrub.
    var scrub: ((InspectorScrub) -> Void)?
    let commit: (Double) -> Void
    @State private var draft = ""
    /// The value the draft started from. A draft equal to it was not typed.
    @State private var base = ""
    /// The value a drag started from. Set only while a drag is under way.
    @State private var scrubStart: Double?
    @State private var scrubSent: Double?
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    init(label: String, icon: OrionIcon? = nil, title: String, value: Double?, rules: InspectorNumberRules = InspectorNumberRules(),
         enabled: Bool = true, scrub: ((InspectorScrub) -> Void)? = nil, commit: @escaping (Double) -> Void) {
        self.label = label; self.icon = icon; self.title = title; self.value = value; self.rules = rules
        self.enabled = enabled; self.scrub = scrub; self.commit = commit
    }

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            handle
            valueArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .inspectorFieldTap($focused, selectAll: true)
        }
        .inspectorFieldBox(focused: focused, onTap: { focusInspectorField($focused, selectAll: true) })
        .frame(maxWidth: .infinity)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .onChange(of: shown, initial: true) { _, text in
            if !focused || draft == base { draft = text }
            base = text
        }
        .onChange(of: focused) { _, isFocused in if !isFocused { submit() } }
        .onDisappear { endScrub() }
    }

    private var textField: some View {
        TextField(title, text: $draft, prompt: Text("Mixed"))
            .textFieldStyle(.plain)
            .font(Inspector.valueFont)
            .monospacedDigit()
            .autocorrectionDisabled()
            .focused($focused)
            .onSubmit(submit)
            .onKeyPress(.upArrow, phases: [.down, .repeat]) { press in
                step(up: true, big: press.modifiers.contains(.shift))
                return .handled
            }
            .onKeyPress(.downArrow, phases: [.down, .repeat]) { press in
                step(up: false, big: press.modifiers.contains(.shift))
                return .handled
            }
            .accessibilityLabel(title)
    }

    /// The number fills the box. With an icon, the suffix stays next to the digits and clicks pass through it.
    @ViewBuilder
    private var valueArea: some View {
        if icon == nil {
            HStack(spacing: 0) {
                textField
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                suffix
            }
        } else {
            ZStack(alignment: .leading) {
                textField
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                HStack(spacing: 0) {
                    Text(draft.isEmpty ? "Mixed" : draft)
                        .font(Inspector.valueFont)
                        .monospacedDigit()
                        .fixedSize()
                        .hidden()
                        .accessibilityHidden(true)
                    suffix
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private var suffix: some View {
        if !rules.suffix.isEmpty, !draft.isEmpty {
            Text(rules.suffix)
                .font(Inspector.valueFont)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var handle: some View {
        let content = Group {
            if let icon {
                OrionIconView(icon)
            } else {
                Text(label)
                    .font(Inspector.labelFont)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
        .contentShape(.rect)
        .accessibilityHidden(true)
        if scrub != nil {
            content
                .pointerStyle(.columnResize)
                .gesture(DragGesture(minimumDistance: 1).onChanged(scrubChanged).onEnded { _ in endScrub() })
        } else {
            content
        }
    }

    private var shown: String { value.map(rules.display) ?? "" }

    /// Where a step or a drag starts: what is typed, else the value, else the low end.
    private var anchor: Double { rules.parse(draft) ?? value ?? rules.range?.lowerBound ?? 0 }

    private func scrubChanged(_ drag: DragGesture.Value) {
        guard let scrub, enabled else { return }
        if scrubStart == nil {
            scrubStart = anchor
            scrubSent = nil
            focused = false
            scrub(.began)
        }
        guard let start = scrubStart else { return }
        let next = rules.scrubbed(from: start, by: drag.translation.width, big: NSEvent.modifierFlags.contains(.shift))
        guard next != scrubSent else { return }
        scrubSent = next
        scrub(.changed(next))
    }

    private func endScrub() {
        guard scrubStart != nil else { return }
        scrubStart = nil
        scrubSent = nil
        scrub?(.ended)
    }

    /// One arrow-key press is one change.
    private func step(up: Bool, big: Bool) {
        guard enabled, scrubStart == nil else { return }
        let next = rules.stepped(anchor, up: up, big: big)
        draft = rules.display(next)
        base = draft
        if value == nil || abs(next - (value ?? 0)) > 0.001 { commit(next) }
    }

    /// Sends only what was typed and differs, so Return followed by a blur is still one step,
    /// and a field left alone never moves the element back after a drag.
    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, text != base, let typed = rules.parse(text) else {
            draft = shown
            base = shown
            return
        }
        let next = rules.clamp(typed)
        guard value == nil || abs(next - (value ?? 0)) > 0.001 else {
            draft = shown
            base = shown
            return
        }
        commit(next)
    }
}
