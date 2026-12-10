import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Which panel the right-hand dock shows. The preview edit panel wins, then the tweak panel, then the shape panel.
enum InspectorDockContent: Equatable {
    case previewEdit
    case tweak
    case shape

    static func choose(previewEditing: Bool, liveScreen: Bool, shapeControls: Bool) -> InspectorDockContent? {
        if previewEditing { return .previewEdit }
        if liveScreen { return .tweak }
        if shapeControls { return .shape }
        return nil
    }
}

/// The inspector column on the right of the Canvas, full height, like a design tool's right sidebar.
/// The board sits beside it, so zoom, fit and the corner controls work on the part you can see.
struct InspectorDock: View {
    let store: BoardStore
    let interaction: BoardInteraction
    /// Set while a screen is awake. The tweak panel replaces the shape panel for that time.
    var liveSession: LiveScreenSession?
    var frame: FrameModel?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let content {
            panel(content)
                .frame(width: Inspector.width)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(WorkspaceChrome.surface(in: scheme))
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(OrionColorRole.border.resolve(in: scheme))
                        .frame(width: OrionSize.border)
                        .accessibilityHidden(true)
                }
        }
    }

    private var content: InspectorDockContent? {
        InspectorDockContent.choose(
            previewEditing: frame?.previewEditor.selection != nil,
            liveScreen: liveSession != nil,
            shapeControls: ShapePanelModel(selected: store.selectedElements).controls.panel)
    }

    @ViewBuilder
    private func panel(_ content: InspectorDockContent) -> some View {
        switch content {
        case .previewEdit:
            if let frame {
                PreviewEditPanel(editor: frame.previewEditor, checkpoints: frame.checkpointing, locked: frame.previewEditLockReason)
            }
        case .tweak:
            if let liveSession {
                TweakPanel(session: liveSession, frame: frame, roomID: store.roomID, screenID: designScreenID(for: liveSession))
            }
        case .shape:
            ShapePanel(store: store, interaction: interaction)
        }
    }

    /// Design screens are `ds-<uuid>` on the board. The design route wants the uuid.
    private func designScreenID(for session: LiveScreenSession) -> String? {
        guard let element = store.document.element(id: session.elementID),
              let boardID = BoardFactory.screenID(fromLink: element.link) else { return nil }
        let prefix = "ds-"
        let lowered = boardID.lowercased()
        guard lowered.hasPrefix(prefix) else { return nil }
        let id = String(lowered.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }
}
