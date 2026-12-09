import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Everything drawn over the board: status, the tool dock, zoom, and the shape or tweak panel.
struct BoardChrome: View {
    let store: BoardStore
    let interaction: BoardInteraction
    /// Task 1.14 passes the picture picker. Until then the image tool only selects itself.
    var onImage: () -> Void = {}
    /// Set while a screen is awake. The tweak panel replaces the shape panel for that time.
    var liveSession: LiveScreenSession? = nil
    /// Used to send "Tell Orion" through the existing design route. Nil in tests that only draw chrome.
    var frame: FrameModel? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            statusStack
            HStack { CanvasDock(store: store, onImage: onImage); Spacer() }
                .padding(.leading, OrionSpacing.md)
            VStack { Spacer(); HStack { Spacer(); ZoomControl(store: store) } }
                .padding(OrionSpacing.md)
            VStack {
                HStack(alignment: .top) {
                    Spacer()
                    if let liveSession {
                        TweakPanel(
                            session: liveSession, frame: frame, roomID: store.roomID,
                            screenID: designScreenID(for: liveSession))
                    } else if ShapePanelModel(selected: store.selectedElements).controls.panel {
                        ShapePanel(store: store, interaction: interaction)
                    }
                }
                Spacer()
            }
            .padding(OrionSpacing.md)
        }
    }

    private var statusStack: some View {
        VStack(spacing: OrionSpacing.xs) {
            if let banner {
                HStack(spacing: OrionSpacing.sm) {
                    Text(banner.text)
                    if let action = banner.action {
                        Button(action.title, action: action.run).buttonStyle(.borderless)
                    }
                }
                .font(OrionFont.ui(size: 13))
                .padding(.horizontal, OrionSpacing.md)
                .padding(.vertical, OrionSpacing.xs)
                .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
            }
            if let notice = store.notice {
                Text(notice)
                    .font(OrionFont.ui(size: 13))
                    .padding(.horizontal, OrionSpacing.md)
                    .padding(.vertical, OrionSpacing.xs)
                    .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
            }
            Spacer()
        }
        .padding(.top, OrionSpacing.md)
        .frame(maxWidth: .infinity)
    }

    private struct Banner {
        struct Action { let title: String; let run: () -> Void }
        let text: String
        let action: Action?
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

    private var banner: Banner? {
        if store.load == .failed {
            return Banner(text: "Couldn't open this Canvas.", action: .init(title: "Try again") { Task { await store.reload() } })
        }
        switch store.sync.phase {
        case .conflict:
            return Banner(text: "This Canvas changed somewhere else.", action: .init(title: "Reload") { Task { await store.reload() } })
        case .failed:
            return Banner(text: "Not saved yet.", action: .init(title: "Retry save") { store.retrySave() })
        default:
            return nil
        }
    }
}
