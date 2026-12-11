import CoreGraphics
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Phone, tablet, or desktop. The raw value is the live engine's form factor.
enum PasteFormFactor: String, CaseIterable, Identifiable, Sendable {
    case phone
    case tablet
    case desktop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .phone: "Phone"
        case .tablet: "Tablet"
        case .desktop: "Desktop"
        }
    }
}

/// The paste-code draft, and where the new screen lands on the board.
@MainActor
@Observable
final class PasteCodeModel {
    var name = "Pasted screen"
    var code = ""
    var formFactor = PasteFormFactor.phone
    private(set) var message: String?
    private(set) var isAdding = false

    var canAdd: Bool { !code.isEmpty && !isAdding }

    /// Pastes the draft. On success the new frame is selected, the camera fits it, and `openScreen` runs.
    /// On failure the draft stays put and `message` is the engine's text. Returns whether the sheet should close.
    func add(engine: any LiveEngine, store: BoardStore, openScreen: (String) -> Void) async -> Bool {
        guard canAdd, store.canEdit else { return false }
        isAdding = true
        defer { isAdding = false }
        message = nil
        let pastedName = name
        let pastedCode = code
        let pastedFactor = formFactor.rawValue
        let result = await engine.livePaste(
            roomID: store.roomID, name: pastedName, code: pastedCode, formFactor: pastedFactor)
        guard !Task.isCancelled else { return false }
        switch result {
        case .created(let boardScreenID, let width, let height):
            return place(boardScreenID: boardScreenID, name: pastedName, width: width, height: height, in: store, openScreen: openScreen)
        case .error(let text):
            message = text
            return false
        }
    }

    /// 80 pt to the right of everything on the board, lined up with that content's top.
    /// An empty board starts at the origin.
    private static func frameRect(width: Double, height: Double, elements: [BoardElement]) -> CGRect {
        guard let bounds = BoardGeometry.bounds(of: elements), !bounds.isNull, !bounds.isInfinite else {
            return CGRect(x: 0, y: 0, width: width, height: height)
        }
        return CGRect(x: bounds.maxX + 80, y: bounds.minY, width: width, height: height)
    }

    private func place(
        boardScreenID: String, name: String, width: Double, height: Double, in store: BoardStore, openScreen: (String) -> Void
    ) -> Bool {
        let rect = Self.frameRect(width: width, height: height, elements: store.elements)
        var element = BoardFactory.screenFrame(screenID: boardScreenID, rect: rect, ids: store.ids)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { element.name = String(trimmed.prefix(60)) }
        let count = store.elements.count
        store.edit { $0.append(element) }
        guard store.elements.count == count + 1 else { return false }
        store.select([element.id])
        store.camera = BoardCamera.fitting(BoardGeometry.bounds(of: element), in: store.viewSize, maxZoom: 1)
        // The existing wake path only opens a screen while Select is the tool.
        store.tool = .select
        openScreen(element.id)
        return true
    }
}

/// Paste code onto the board. Drawn with `OrionDialog`, over the canvas.
struct PasteCodeSheet: View {
    let engine: any LiveEngine
    let store: BoardStore
    let onOpen: @MainActor (String) -> Void
    let onDismiss: @MainActor () -> Void

    @State private var model: PasteCodeModel
    @State private var pending: Task<Void, Never>?
    @Environment(\.colorScheme) private var scheme

    init(
        engine: any LiveEngine, store: BoardStore, onOpen: @escaping @MainActor (String) -> Void,
        onDismiss: @escaping @MainActor () -> Void, model: PasteCodeModel = PasteCodeModel()
    ) {
        self.engine = engine
        self.store = store
        self.onOpen = onOpen
        self.onDismiss = onDismiss
        _model = State(initialValue: model)
    }

    var body: some View {
        @Bindable var model = model
        OrionDialog(
            title: Text("Paste code"),
            actionTitle: "Add to Canvas",
            canConfirm: model.canAdd,
            onCancel: cancel,
            onConfirm: confirm
        ) {
            PasteCodeNameField(name: $model.name, enabled: !model.isAdding)
            PasteCodeEditor(code: model.code, editable: !model.isAdding) { model.code = $0 }
            Text("React (with Tailwind and Lucide icons) or plain HTML.")
                .font(OrionFont.ui(size: 12))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .fixedSize(horizontal: false, vertical: true)
            PasteCodeSizePicker(selection: $model.formFactor, enabled: !model.isAdding)
            if let message = model.message, !message.isEmpty {
                Text(message)
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColorRole.danger.resolve(in: scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private func confirm() {
        guard model.canAdd else { return }
        pending = Task { await finish() }
    }

    private func finish() async {
        let added = await model.add(engine: engine, store: store, openScreen: onOpen)
        guard !Task.isCancelled, added else { return }
        onDismiss()
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
        onDismiss()
    }
}

/// The name box. The caption is hidden from VoiceOver because the field already says "Name".
private struct PasteCodeNameField: View {
    @Binding var name: String
    let enabled: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xxs) {
            Text("Name")
                .font(OrionFont.ui(size: 12))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .accessibilityHidden(true)
            TextField("Name", text: $name)
                .orionDialogField()
                .accessibilityLabel("Name")
                .disabled(!enabled)
        }
    }
}

/// The code editor, 320 pt tall, with the same border as the code panel.
private struct PasteCodeEditor: View {
    let code: String
    let editable: Bool
    let onType: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        CodeTextView(
            text: code,
            file: "",
            kind: "react",
            editable: editable,
            palette: CodePalette(scheme: scheme),
            onType: onType
        )
        .frame(height: 320)
        .clipShape(.rect(cornerRadius: OrionRadius.small))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.small)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme))
        }
    }
}

/// Phone, tablet, and desktop, in that order.
private struct PasteCodeSizePicker: View {
    @Binding var selection: PasteFormFactor
    let enabled: Bool

    var body: some View {
        Picker("Size", selection: $selection) {
            ForEach(PasteFormFactor.allCases) { factor in
                Text(factor.title).tag(factor)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel("Size")
        .disabled(!enabled)
    }
}
