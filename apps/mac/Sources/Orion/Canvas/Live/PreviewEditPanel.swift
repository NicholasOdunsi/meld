import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Native replacement for the web preview-edit panel. Every control goes through `PreviewEditor.handle`.
struct PreviewEditPanel: View {
    let editor: PreviewEditor
    var checkpoints: CheckpointCoordinator?
    var locked: (String) -> String? = { _ in nil }
    private let seed: [LayerNode]
    @State private var tab: PreviewEditTab
    @State private var instruction = ""
    @FocusState private var instructionFocused: Bool
    @FocusState private var panelFocused: Bool
    @Environment(\.colorScheme) private var scheme

    init(
        editor: PreviewEditor, tab: PreviewEditTab = .edit, seed: [LayerNode] = [],
        checkpoints: CheckpointCoordinator? = nil, locked: @escaping (String) -> String? = { _ in nil }
    ) {
        self.editor = editor
        self.checkpoints = checkpoints
        self.locked = locked
        self.seed = seed
        _tab = State(initialValue: tab)
    }

    var body: some View {
        HuggingHeight {
            ScrollView {
                panelContent
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: 240)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .background(WorkspaceChrome.surface(in: scheme), in: .rect(cornerRadius: OrionRadius.medium))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.medium)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: OrionSize.border)
        }
        .focusable()
        .focused($panelFocused)
        .focusEffectDisabled()
        .onKeyPress(.delete, phases: .down) { _ in deletePressed() }
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.md) {
                PreviewEditTabBar(
                    tab: tab,
                    structureEnabled: structureEnabled,
                    choose: { tab = $0; panelFocused = true },
                    insert: { snippet, position in insertSnippet(snippet, position) },
                    remove: {
                        panelFocused = true
                        removeSelection()
                    }
                )
                if let bannerText {
                    PreviewEditBanner(text: bannerText)
                }
                switch tab {
                case .edit:
                    if showsFields {
                        PreviewEditFields(rows: model.rows, enabled: controlsEnabled, detail: readOnlyDetail, onCommit: commit)
                    }
                    PreviewEditFooter(
                        canUndo: canUndo,
                        canRedo: canRedo,
                        canType: controlsEnabled,
                        canSend: canSend,
                        instruction: $instruction,
                        instructionFocused: $instructionFocused,
                        onUndo: { send(.undo) },
                        onRedo: { send(.redo) },
                        onSend: describe,
                        onClose: { send(.close) }
                    )
                case .layers:
                    LayersTab(editor: editor, seed: seed) { panelFocused = true }
                case .styles:
                    StylesTab(editor: editor)
                case .brand:
                    BrandTab(editor: editor)
                case .pages:
                    PagesTab(editor: editor)
                case .history:
                    if let checkpoints {
                        HistoryTab(editor: editor, checkpoints: checkpoints, locked: locked)
                    }
                }
        }
        .padding(OrionSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var model: TweakPanelModel {
        TweakPanelModel(fields: showsFields ? coreFields(editor.selection?.fields) : nil, label: "")
    }

    private var showsFields: Bool {
        plain(editor.selection?.locked) == nil && editor.selection?.fields != nil
    }

    private var bannerText: String? {
        plain(editor.selection?.locked) ?? plain(editor.selection?.reason)
    }

    private var controlsEnabled: Bool {
        plain(editor.selection?.locked) == nil && editor.selection?.pending != true
    }

    private var canUndo: Bool { controlsEnabled && editor.selection?.canUndo == true }
    private var canRedo: Bool { controlsEnabled && editor.selection?.canRedo == true }
    private var canSend: Bool {
        controlsEnabled && !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var structureEnabled: Bool { controlsEnabled && editor.hasSource }

    private var readOnlyDetail: [String: String] {
        guard let fields = editor.selection?.fields else { return [:] }
        var detail: [String: String] = [:]
        for (key, field) in fields {
            if let value = field.value { detail[key] = value }
        }
        return detail
    }

    private func plain(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    /// `PreviewEditor.FieldState` and the live screen's `FieldState` are different types with the same three properties.
    private func coreFields(_ fields: [String: PreviewEditor.FieldState]?) -> [String: FieldState]? {
        guard let fields else { return nil }
        var mapped: [String: FieldState] = [:]
        mapped.reserveCapacity(fields.count)
        for (key, field) in fields {
            mapped[key] = FieldState(editable: field.editable, value: field.value, runs: field.runs)
        }
        return mapped
    }

    private func commit(_ row: TweakPanelModel.Row, _ value: String) {
        guard controlsEnabled else { return }
        switch row {
        case .text(let index, _):
            send(.tweak(field: "text", value: value, index: index))
        case .colour(let field, _):
            send(.tweak(field: field, value: value, index: nil))
        case .number(let field, _, _):
            send(.tweak(field: field, value: value, index: nil))
        case .weight:
            send(.tweak(field: "fontWeight", value: value, index: nil))
        case .family:
            send(.tweak(field: "fontFamily", value: value, index: nil))
        case .readOnly:
            break
        }
    }

    private func describe() {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend else { return }
        instruction = ""
        send(.describe(String(text.prefix(8_000))))
    }

    private func insertSnippet(_ snippet: String, _ position: String) {
        guard structureEnabled else { return }
        send(.insert(snippet: snippet, position: position))
    }

    private func removeSelection() {
        guard structureEnabled else { return }
        send(.remove)
    }

    private func deletePressed() -> KeyPress.Result {
        guard !instructionFocused, structureEnabled else { return .ignored }
        send(.remove)
        return .handled
    }

    private func send(_ request: PreviewRequest) {
        Task { await editor.handle(request) }
    }
}

/// Uses the content's ideal height, and shrinks to the parent's offer when that is shorter so the scroll view can scroll.
private struct HuggingHeight: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = proposal.width ?? child.sizeThatFits(.unspecified).width
        let ideal = child.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let limit = proposal.height.flatMap { $0.isFinite ? $0 : nil } ?? ideal.height
        return CGSize(width: width, height: min(ideal.height, max(limit, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        subviews.first?.place(
            at: bounds.origin,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

private struct PreviewEditBanner: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(OrionFont.ui(size: 13))
            .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(OrionSpacing.xs)
            .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
            .overlay {
                RoundedRectangle(cornerRadius: OrionRadius.small)
                    .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: OrionSize.border)
            }
    }
}

private struct PreviewEditFields: View {
    let rows: [TweakPanelModel.Row]
    let enabled: Bool
    let detail: [String: String]
    let onCommit: (TweakPanelModel.Row, String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.md) {
            group("Text", rows.filter { $0.field == "text" })
            group("Colour", rows.filter { $0.field == "color" || $0.field == "backgroundColor" })
            group("Type", rows.filter { $0.field == "fontSize" || $0.field == "fontWeight" || $0.field == "fontFamily" })
            group("Spacing", rows.filter { $0.field == "padding" || $0.field == "gap" })
            group("Shape", rows.filter { $0.field == "borderRadius" || $0.field == "width" || $0.field == "height" })
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ rows: [TweakPanelModel.Row]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: OrionSpacing.xs) {
                Text(title)
                    .font(OrionFont.ui(size: 12, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                ForEach(rows, id: \.id) { row in
                    TweakFieldRow(row: row, enabled: enabled, detail: detail[row.field]) { value in
                        onCommit(row, value)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct PreviewEditFooter: View {
    let canUndo: Bool
    let canRedo: Bool
    let canType: Bool
    let canSend: Bool
    @Binding var instruction: String
    var instructionFocused: FocusState<Bool>.Binding
    let onUndo: () -> Void
    let onRedo: () -> Void
    let onSend: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(spacing: OrionSpacing.xs) {
                Button("Undo", action: onUndo)
                    .disabled(!canUndo)
                Button("Redo", action: onRedo)
                    .disabled(!canRedo)
                Spacer(minLength: 0)
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            TweakTextInput(title: "Tell Orion what to change", text: $instruction, focused: instructionFocused, onSubmit: onSend)
                .disabled(!canType)
            HStack(spacing: OrionSpacing.xs) {
                Spacer(minLength: 0)
                Button("Send", action: onSend)
                    .disabled(!canSend)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Close", action: onClose)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            }
        }
    }
}
