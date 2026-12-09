import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// `[–] [100%] [+]` in the bottom-right corner. The percentage opens the zoom menu.
struct ZoomControl: View {
    let store: BoardStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            ZoomStepButton(icon: .minus, label: "Zoom out", action: zoomOut)
            Menu {
                Button("Zoom to 50%", action: zoomTo50)
                Button("Zoom to 100%", action: zoomTo100)
                Button("Zoom to 200%", action: zoomTo200)
                Button("Zoom to fit", action: zoomToFit)
            } label: {
                Text(percentage)
                    .font(OrionFont.ui(size: 12))
                    .frame(minWidth: OrionSpacing.xxl, minHeight: OrionSpacing.xl)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            ZoomStepButton(icon: .plus, label: "Zoom in", action: zoomIn)
        }
        .padding(.horizontal, OrionSpacing.xs)
        .padding(.vertical, OrionSpacing.xxs)
        .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        .background(WorkspaceChrome.surface(in: scheme), in: .rect(cornerRadius: OrionRadius.medium))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.medium)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme))
        }
    }

    private var percentage: String {
        "\(Int((store.camera.zoom * 100).rounded()))%"
    }

    private func zoomOut() { step(inward: false) }
    private func zoomIn() { step(inward: true) }

    private func step(inward: Bool) {
        store.zoom(to: BoardCamera.nextZoom(after: store.camera.zoom, zoomingIn: inward))
    }

    private func zoomTo50() { store.zoom(to: 0.5) }
    private func zoomTo100() { store.zoom(to: 1) }
    private func zoomTo200() { store.zoom(to: 2) }
    private func zoomToFit() { store.fitAll() }
}

private struct ZoomStepButton: View {
    let icon: OrionIcon
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(label)
            } icon: {
                PixelIconView(icon)
            }
            .labelStyle(.iconOnly)
            .frame(width: OrionSpacing.xl, height: OrionSpacing.xl)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
    }
}
