import OrionDesignSystem
import SwiftUI

/// Everything drawn over the board. This task adds the status banner; Task 1.13 adds the dock,
/// zoom control and shape panel.
struct BoardChrome: View {
    let store: BoardStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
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
