import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The rows a picked element offers, in the live field order.
struct TweakPanelModel {
    enum Row: Equatable {
        case text(index: Int, value: String)
        case colour(field: String, value: String?)
        case number(field: String, value: String?, unit: String)
        case weight(String?)
        case family(String?)
        case readOnly(field: String)

        var field: String {
            switch self {
            case .text: "text"
            case .colour(let field, _), .number(let field, _, _), .readOnly(let field): field
            case .weight: "fontWeight"
            case .family: "fontFamily"
            }
        }

        var id: String {
            if case .text(let index, _) = self { "text-\(index)" } else { field }
        }
    }

    static let fieldOrder = [
        "text", "color", "backgroundColor", "fontSize", "fontWeight", "fontFamily",
        "padding", "gap", "borderRadius", "width", "height",
    ]

    let label: String
    let rows: [Row]

    init(fields: [String: FieldState]?, label: String) {
        self.label = label
        self.rows = Self.rows(from: fields)
    }

    private static let numberUnits = [
        "fontSize": "px", "padding": "px", "gap": "px", "borderRadius": "px", "width": "px", "height": "px",
    ]

    private static func rows(from fields: [String: FieldState]?) -> [Row] {
        guard let fields else { return [] }
        var rows: [Row] = []
        for field in fieldOrder {
            guard let state = fields[field] else { continue }
            if !state.editable {
                rows.append(.readOnly(field: field))
                continue
            }
            switch field {
            case "text":
                appendText(state, to: &rows)
            case "color", "backgroundColor":
                rows.append(.colour(field: field, value: state.value))
            case "fontWeight":
                rows.append(.weight(state.value))
            case "fontFamily":
                rows.append(.family(state.value))
            default:
                if let unit = numberUnits[field] {
                    rows.append(.number(field: field, value: state.value, unit: unit))
                }
            }
        }
        return rows
    }

    /// One row per run, at most eight. A single value is the first run.
    private static func appendText(_ state: FieldState, to rows: inout [Row]) {
        let runs = state.runs ?? []
        if runs.isEmpty {
            rows.append(.text(index: 0, value: state.value ?? ""))
            return
        }
        for (index, value) in runs.prefix(8).enumerated() {
            rows.append(.text(index: index, value: value))
        }
    }
}

/// Native tweak controls for the one live screen. Sits where the shape panel sits.
struct TweakPanel: View {
    private static let textFields: Set<String> = ["text"]
    private static let colourFields: Set<String> = ["color", "backgroundColor"]
    private static let typeFields: Set<String> = ["fontSize", "fontWeight", "fontFamily"]
    private static let spacingFields: Set<String> = ["padding", "gap"]
    private static let shapeFields: Set<String> = ["borderRadius", "width", "height"]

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
    @State private var contentHeight: CGFloat = 0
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
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                ZStack(alignment: .topLeading) {
                    tweakControls
                        .frame(maxWidth: .infinity, maxHeight: tab == .tweak ? .none : 0, alignment: .topLeading)
                        .clipped()
                        .opacity(tab == .tweak ? 1 : 0)
                        .allowsHitTesting(tab == .tweak)
                        .accessibilityHidden(tab != .tweak)
                    CodePanel(session: session)
                        .id(ObjectIdentifier(session))
                        .padding(OrionSpacing.sm)
                        .frame(maxWidth: .infinity, maxHeight: tab == .code ? .none : 0, alignment: .topLeading)
                        .clipped()
                        .opacity(tab == .code ? 1 : 0)
                        .allowsHitTesting(tab == .code)
                        .accessibilityHidden(tab != .code)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: TweakContentHeight.self, value: proxy.size.height)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Inspector.width, alignment: .topLeading)
        .frame(maxHeight: contentHeight > 0 ? contentHeight : nil)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .background(WorkspaceChrome.surface(in: scheme), in: .rect(cornerRadius: OrionRadius.medium))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.medium)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme))
        }
        .onPreferenceChange(TweakContentHeight.self) { newValue in
            guard newValue > 0, abs(newValue - contentHeight) > 0.5 else { return }
            contentHeight = newValue
        }
        .onChange(of: session.fields, initial: true) { _, fields in absorbFields(fields) }
        .onChange(of: pickedSrc) { _, src in notePick(src) }
    }

    /// The Tweak and Code switch, then the picked element's name.
    private var header: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            Picker("Panel", selection: $tab) {
                Text("Tweak").tag(PanelTab.tweak)
                Text("Code").tag(PanelTab.code)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .accessibilityLabel("Panel")
            if tab == .tweak, !model.label.isEmpty {
                Text(model.label)
                    .font(OrionFont.ui(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(OrionSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { InspectorHairline() }
    }

    @ViewBuilder
    private var tweakControls: some View {
        VStack(alignment: .leading, spacing: 0) {
            if fullyLocked {
                lockedNote
                    .padding(OrionSpacing.sm)
                    .overlay(alignment: .bottom) { InspectorHairline() }
            } else {
                section("Text", rows: rows(in: Self.textFields))
                section("Colour", rows: rows(in: Self.colourFields))
                section("Type", rows: rows(in: Self.typeFields))
                section("Spacing", rows: rows(in: Self.spacingFields))
                section("Shape", rows: rows(in: Self.shapeFields))
            }
            footer
                .padding(OrionSpacing.sm)
        }
    }

    private var lockedNote: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            Text("This one is built from code, so it can't be changed here.")
                .font(Inspector.labelFont)
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .fixedSize(horizontal: false, vertical: true)
            Button("Describe to Orion", action: describe)
                .buttonStyle(.borderless)
                .foregroundStyle(OrionColorRole.accent.resolve(in: scheme))
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(spacing: OrionSpacing.xs) {
                Button("Undo", action: undo)
                    .disabled(!session.canUndo)
                Button("Redo", action: redo)
                    .disabled(!session.canRedo)
                Spacer(minLength: 0)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            HStack(spacing: OrionSpacing.xs) {
                TweakTextInput(title: "Tell Orion what to change", text: $instruction, focused: $instructionFocused, onSubmit: send)
                    .disabled(sending)
                Button("Send", action: send)
                    .disabled(!canSend)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if showSent {
                Text("Sent to Orion")
                    .font(Inspector.labelFont)
                    .padding(.horizontal, OrionSpacing.sm)
                    .padding(.vertical, OrionSpacing.xxs)
                    .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, rows: [TweakPanelModel.Row]) -> some View {
        if !rows.isEmpty {
            InspectorSection(title: title) {
                ForEach(rows, id: \.id) { row in
                    TweakFieldRow(row: row, enabled: canTweak, detail: detail(for: row)) { value in
                        commit(row, value)
                    }
                }
            }
        }
    }

    private var model: TweakPanelModel {
        TweakPanelModel(fields: fullyLocked ? nil : showingFields, label: session.picked?.label ?? "")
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

    private func rows(in fields: Set<String>) -> [TweakPanelModel.Row] {
        model.rows.filter { fields.contains($0.field) }
    }

    private func detail(for row: TweakPanelModel.Row) -> String? {
        guard case .readOnly(let field) = row else { return nil }
        return showingFields?[field]?.value
    }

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

    private func commit(_ row: TweakPanelModel.Row, _ value: String) {
        guard canTweak else { return }
        let field: String
        let index: Int?
        switch row {
        case .text(let run, _):
            field = "text"
            index = run
        case .colour(let name, _):
            field = name
            index = nil
        case .number(let name, _, _):
            field = name
            index = nil
        case .weight:
            field = "fontWeight"
            index = nil
        case .family:
            field = "fontFamily"
            index = nil
        case .readOnly:
            return
        }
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

private struct TweakContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
