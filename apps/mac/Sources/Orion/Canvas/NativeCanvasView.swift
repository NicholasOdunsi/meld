import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The native Canvas board.
struct NativeCanvasView: View {
    let store: BoardStore
    let screenImage: (String) -> NSImage?
    let libraryImage: (String) -> NSImage?
    @State private var interaction: BoardInteraction
    @Environment(\.colorScheme) private var scheme

    init(store: BoardStore, screenImage: @escaping (String) -> NSImage?, libraryImage: @escaping (String) -> NSImage?) {
        self.store = store
        self.screenImage = screenImage
        self.libraryImage = libraryImage
        _interaction = State(initialValue: BoardInteraction(store: store))
    }

    var body: some View {
        ZStack {
            Canvas(rendersAsynchronously: false) { context, size in
                renderer.draw(store.elements, selection: store.selection, marquee: store.marquee,
                              editingTextID: store.editingTextID, in: &context, size: size)
            }
            .accessibilityLabel("Canvas")
            BoardEventCatcher(interaction: interaction)
            BoardTextEditor(store: store, interaction: interaction)
            BoardChrome(store: store, interaction: interaction)
        }
        .background(OrionColorRole.canvas.resolve(in: scheme))
        .clipped()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            store.viewSize = size
            fitIfNeeded()
        }
        .onChange(of: store.needsInitialFit) { fitIfNeeded() }
        .task(id: store.roomID) { await store.open() }
        .onDisappear { Task { await store.flushSave() } }
    }

    private var renderer: BoardRenderer {
        BoardRenderer(
            camera: store.camera, dark: scheme == .dark, screenImage: screenImage, libraryImage: libraryImage,
            textColor: OrionColorRole.textPrimary.resolve(in: scheme),
            gridColor: OrionColorRole.border.resolve(in: scheme),
            selectionColor: OrionColorRole.selection.resolve(in: scheme)
        )
    }

    private func fitIfNeeded() {
        guard store.needsInitialFit, store.viewSize.width > 0 else { return }
        store.fitAll()
        store.didFit()
    }
}
