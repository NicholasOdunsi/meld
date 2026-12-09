import OrionDesignSystem
import SwiftUI

/// Everything drawn over the board: status, the tool dock, zoom, and the shape panel.
struct BoardChrome: View {
    let store: BoardStore
    let interaction: BoardInteraction
    /// Task 1.14 passes the picture picker. Until then the image tool only selects itself.
    var onImage: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            statusStack
            HStack { CanvasDock(store: store, onImage: onImage); Spacer() }
                .padding(.leading, OrionSpacing.md)
            VStack { Spacer(); HStack { Spacer(); ZoomControl(store: store) } }
                .padding(OrionSpacing.md)
            VStack {
                HStack {
                    Spacer()
                    if ShapePanelModel(selected: store.selectedElements).controls.panel {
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
