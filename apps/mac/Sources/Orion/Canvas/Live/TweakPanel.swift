import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Native tweak controls for the one live screen. Sits in the inspector dock where the shape panel sits, and
/// looks like it: section headers, compact fields with icons, colour rows with the picker. Only the controls
/// that matter for the picked element show, each filled with what the page drew.
struct TweakPanel: View {
    let session: LiveScreenSession
    var frame: FrameModel?
    var roomID: String = ""
    var screenID: String?

    @State private var instruction = ""
    @State private var sending = false
    @State private var showSent = false
    @State private var sentToken = 0
    @State private var keptFields: [String: FieldState]?
    @State private var keptSrc: String?
    @State private var pendingNewPick = false
    @State private var tab: PanelTab = .tweak
    @FocusState private var instructionFocused: Bool
    @Environment(\.colorScheme) private var scheme

    private enum PanelTab: Hashable {
        case tweak, code
    }

    init(session: LiveScreenSession, frame: FrameModel? = nil, roomID: String = "", screenID: String? = nil) {
        self.session = session
        self.frame = frame
        self.roomID = roomID
        self.screenID = screenID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ZStack(alignment: .top) {
                tweakBody
                    .opacity(tab == .tweak ? 1 : 0)
                    .allowsHitTesting(tab == .tweak)
                    .accessibilityHidden(tab != .tweak)
                ScrollView {
                    CodePanel(session: session)
                        .id(ObjectIdentifier(session))
                        .padding(OrionSpacing.sm)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .opacity(tab == .code ? 1 : 0)
                .allowsHitTesting(tab == .code)
                .accessibilityHidden(tab != .code)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: Inspector.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .onChange(of: session.fields, initial: true) { _, fields in absorbFields(fields) }
        .onChange(of: pickedSrc) { _, src in notePick(src) }
    }

    // MARK: - Header

    /// The Tweak and Code switch with undo and redo beside it, then the picked element's name.
    private var header: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(spacing: OrionSpacing.xxs) {
                Picker("Panel", selection: $tab) {
                    Text("Tweak").tag(PanelTab.tweak)
                    Text("Code").tag(PanelTab.code)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Panel")
                Spacer(minLength: OrionSpacing.xs)
                if showsTweakControls {
                    TweakIconButton(icon: .arrowUUpLeft, label: "Undo", enabled: session.canUndo, action: undo)
                    TweakIconButton(icon: .arrowUUpRight, label: "Redo", enabled: session.canRedo, action: redo)
                }
            }
            .frame(minHeight: Inspector.fieldHeight)
            if showsTweakControls, !label.isEmpty {
                Text(label)
                    .font(Inspector.titleFont)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(OrionSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { InspectorHairline() }
    }

    // MARK: - Tweak tab

    @ViewBuilder
    private var tweakBody: some View {
        if session.picked == nil {
            Text("Click something in the screen to edit it.")
                .font(Inspector.labelFont)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .fixedSize(horizontal: false, vertical: true)
                .padding(OrionSpacing.sm)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    sections
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: .infinity, alignment: .top)
                composer
            }
        }
    }

    @ViewBuilder
    private var sections: some View {
        let model = model
        VStack(alignment: .leading, spacing: 0) {
            if fullyLocked {
                note("This one is built from code, so it can't be changed here.")
            } else if showingFields != nil, model.isEmpty {
                note("Nothing here can be changed directly.")
            } else {
                if model.showsContent {
                    InspectorSection(title: "Content") { contentRows(model) }
                }
                if model.showsTypography {
                    InspectorSection(title: "Typography") { typographyRows(model) }
                }
                if let color = model.color {
                    InspectorSection(title: "Color") {
                        TweakColourField(title: "Color", value: color, enabled: canTweak) { commit("color", $0) }
                    }
                }
                if model.showsLayout {
                    InspectorSection(title: "Layout") { layoutRows(model) }
                }
                if case .some(let fill) = model.fill {
                    InspectorSection(title: "Fill") {
                        TweakColourField(title: "Fill", value: fill, enabled: canTweak) { commit("backgroundColor", $0) }
                    }
                }
                if let radius = model.radius {
                    InspectorSection(title: "Appearance") {
                        HStack(alignment: .top, spacing: OrionSpacing.xs) {
                            InspectorCaptioned(caption: "Radius") {
                                TweakNumberField(label: "Radius", icon: .cornerRadius, title: "Corner radius", value: radius,
                                                 rules: Self.radiusRules, enabled: canTweak) { commit("borderRadius", $0) }
                            }
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                }
            }
        }
    }

    private func contentRows(_ model: LiveTweakModel) -> some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            ForEach(model.texts, id: \.index) { run in
                TweakTextField(title: model.texts.count > 1 ? "Text \(run.index + 1)" : "Text",
                               showsTitle: model.texts.count > 1, incoming: run.value, enabled: canTweak) { value in
                    commit("text", value, index: run.index)
                }
            }
        }
    }

    /// Font, then size and weight side by side.
    private func typographyRows(_ model: LiveTweakModel) -> some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            if let font = model.font {
                InspectorMenuField(title: "Font", options: LiveTweakModel.families.map(\.value),
                                   selection: font.name == nil ? font.key : Self.namedFont,
                                   name: Self.familyName, otherName: font.name) { key in
                    commit("fontFamily", key)
                }
            }
            if model.fontSize != nil || model.fontWeight != nil {
                HStack(spacing: OrionSpacing.xs) {
                    if let size = model.fontSize {
                        TweakNumberField(label: "Size", icon: .textT, title: "Font size", value: size, rules: Self.fontSizeRules,
                                         enabled: canTweak) { commit("fontSize", $0) }
                            .help("Size")
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                    if let weight = model.fontWeight {
                        InspectorMenuField(title: "Weight", options: LiveTweakModel.weights.map(\.value), selection: weight,
                                           name: Self.weightName) { value in
                            guard value != weight else { return }
                            commit("fontWeight", value)
                        }
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                    }
                }
            }
        }
        .disabled(!canTweak)
    }

    /// Width and height, then padding and gap under small captions.
    private func layoutRows(_ model: LiveTweakModel) -> some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            if model.width != nil || model.height != nil {
                HStack(spacing: OrionSpacing.xs) {
                    numberOrGap(model.width) { value in
                        TweakNumberField(label: "W", title: "Width", value: value, rules: Self.sizeRules, enabled: canTweak) {
                            commit("width", $0)
                        }
                    }
                    numberOrGap(model.height) { value in
                        TweakNumberField(label: "H", title: "Height", value: value, rules: Self.sizeRules, enabled: canTweak) {
                            commit("height", $0)
                        }
                    }
                }
            }
            if model.padding != nil || model.gap != nil {
                HStack(alignment: .top, spacing: OrionSpacing.xs) {
                    numberOrGap(model.padding) { value in
                        InspectorCaptioned(caption: "Padding") {
                            TweakNumberField(label: "Padding", icon: .boundingBox, title: "Padding", value: value,
                                             rules: Self.spaceRules, enabled: canTweak) { commit("padding", $0) }
                        }
                    }
                    numberOrGap(model.gap) { value in
                        InspectorCaptioned(caption: "Gap") {
                            TweakNumberField(label: "Gap", icon: .arrowsInLineHorizontal, title: "Gap", value: value,
                                             rules: Self.spaceRules, enabled: canTweak) { commit("gap", $0) }
                        }
                    }
                }
            }
        }
    }

    /// Keeps half-width fields half wide when their partner is hidden.
    @ViewBuilder
    private func numberOrGap<Field: View>(_ value: Double?, @ViewBuilder field: (Double) -> Field) -> some View {
        if let value {
            field(value)
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
        }
    }

    private func note(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            Text(text)
                .font(Inspector.labelFont)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .fixedSize(horizontal: false, vertical: true)
            Button("Describe to Orion", action: describe)
                .buttonStyle(.borderless)
                .foregroundStyle(OrionColorRole.accent.resolve(in: scheme))
        }
        .padding(OrionSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { InspectorHairline() }
    }

    /// "Tell Orion what to change", pinned to the bottom of the panel.
    private var composer: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            if showSent {
                Text("Sent to Orion")
                    .font(Inspector.captionFont)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            HStack(alignment: .bottom, spacing: OrionSpacing.xxs) {
                TextField("Tell Orion what to change", text: $instruction, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Inspector.valueFont)
                    .lineLimit(1...4)
                    .focused($instructionFocused)
                    .onSubmit(send)
                    .disabled(sending)
                    .padding(.vertical, OrionSpacing.xxs)
                    .accessibilityLabel("Tell Orion what to change")
                TweakIconButton(icon: .paperPlaneRight, label: "Send", enabled: canSend, action: send)
            }
            .inspectorFieldBox(focused: instructionFocused)
        }
        .padding(OrionSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { InspectorHairline() }
    }

    // MARK: - Values

    private static let namedFont = "named"
    private static let fontSizeRules = InspectorNumberRules(range: 1...400, suffix: "px")
    private static let sizeRules = InspectorNumberRules(range: 0...10_000)
    private static let spaceRules = InspectorNumberRules(range: 0...1_000)
    private static let radiusRules = InspectorNumberRules(range: 0...1_000)

    private static func familyName(_ key: String) -> String {
        LiveTweakModel.families.first { $0.value == key }?.label ?? key
    }

    private static func weightName(_ value: String) -> String {
        LiveTweakModel.weights.first { $0.value == value }?.label ?? value
    }

    private var label: String { LiveTweakModel.displayName(label: session.picked?.label ?? "", tag: session.tag) }

    private var showsTweakControls: Bool { tab == .tweak && session.picked != nil }

    private var model: LiveTweakModel {
        LiveTweakModel(fields: fullyLocked ? nil : showingFields, computed: session.computed, tag: session.tag)
    }

    private var showingFields: [String: FieldState]? {
        guard session.picked != nil else { return nil }
        if let fields = session.fields { return fields }
        guard !pendingNewPick else { return nil }
        return keptFields
    }

    private var fullyLocked: Bool {
        guard session.picked != nil else { return false }
        if !session.editable { return true }
        guard let fields = showingFields, !fields.isEmpty else { return false }
        return fields.values.allSatisfy { !$0.editable }
    }

    private var canTweak: Bool {
        session.editable && session.state == .live && !fullyLocked
    }

    private var canSend: Bool {
        frame != nil && !sending && !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var pickedSrc: String? { session.picked?.src }

    /// Keeps the last fields while a tweak's new byte range is inspected, so the panel does not blank.
    private func absorbFields(_ fields: [String: FieldState]?) {
        if let fields {
            keptFields = fields
            keptSrc = session.picked?.src
            pendingNewPick = false
            return
        }
        if session.picked == nil || pendingNewPick {
            keptFields = nil
            keptSrc = nil
            pendingNewPick = false
        }
    }

    private func notePick(_ src: String?) {
        guard let src else {
            keptFields = nil
            keptSrc = nil
            pendingNewPick = false
            return
        }
        if session.fields != nil, src != keptSrc {
            pendingNewPick = true
        }
    }

    // MARK: - Actions

    private func commit(_ field: String, _ value: Double) {
        commit(field, LiveTweakModel.numberText(value))
    }

    private func commit(_ field: String, _ value: String, index: Int? = nil) {
        guard canTweak else { return }
        Task { await session.tweak(field: field, value: value, index: index) }
    }

    private func undo() { Task { await session.undo() } }
    private func redo() { Task { await session.redo() } }
    private func describe() { instructionFocused = true }

    private func send() {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending, let frame else { return }
        sending = true
        let message = String(text.prefix(4_000))
        instruction = ""
        sentToken += 1
        let token = sentToken
        let roomID = roomID
        let screenID = screenID
        Task { @MainActor in
            let status = await frame.startWalyDesign(roomID: roomID, instruction: message, name: nil, screenID: screenID)
            sending = false
            switch status {
            case .queued, .pending, .ready:
                showSent = true
                try? await Task.sleep(for: .seconds(2))
                if sentToken == token { showSent = false }
            case .failed:
                instruction = message
            }
        }
    }
}
