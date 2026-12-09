import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The switch between the Mac-drawn Canvas and the web one. A missing key reads as off.
enum NativeCanvas {
    static let defaultsKey = "orion.nativeCanvas"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: defaultsKey) }
}

/// The native board for the project's open chat. Moves the camera to the Star or
/// screen the frame asks for, once the board has loaded.
struct NativeCanvasHost: View {
    private static let starSize = CGSize(width: 960, height: 640)
    /// Same gap the web leaves before a new Star area (`nextFramePosition`).
    private static let starGap = 80.0

    let frame: FrameModel
    @Environment(\.colorScheme) private var scheme

    init(frame: FrameModel) {
        self.frame = frame
    }

    var body: some View {
        if let roomID = frame.visibleStream?.roomID {
            let store = frame.boardStore(for: roomID)
            NativeCanvasView(store: store, images: frame.boardImages, screenImage: { screenImage(for: $0) })
                // A new room is a new board, with its own pointer state.
                .id(roomID)
                .onChange(of: focusKey(for: store), initial: true) { focus(store) }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OrionColorRole.canvas.resolve(in: scheme))
        }
    }

    /// Changes when a new focus is asked for, and when the board finishes loading and its first fit.
    private func focusKey(for store: BoardStore) -> String {
        let ready = store.load == .ready && !store.needsInitialFit
        return [
            store.roomID, ready ? "ready" : "waiting", frame.canvasStarID ?? "", frame.canvasScreenID ?? "",
            frame.workspaceScreenFocus?.requestID.uuidString ?? "",
        ].joined(separator: "|")
    }

    private func focus(_ store: BoardStore) {
        guard store.load == .ready, !store.needsInitialFit, store.viewSize.width > 0 else { return }
        if let starID = frame.canvasStarID {
            focusStar(starID, in: store)
        } else if let screenID = frame.canvasScreenID {
            focusScreen(screenID, in: store)
        } else if let request = frame.workspaceScreenFocus, request.roomID == store.roomID {
            focusScreen(request.screenID, in: store)
        } else {
            store.fitAll()
        }
    }

    /// Fits the Star's area, adding a 960 × 640 one right of everything else when it's missing.
    private func focusStar(_ starID: String, in store: BoardStore) {
        // The web only names areas after uuid Star ids (`starSectionId`).
        guard UUID(uuidString: starID) != nil else { return }
        let sectionID = "star-section-" + starID.lowercased()
        let exists = store.elements.contains { $0.id == sectionID && $0.kind == .frame && !$0.isDeleted }
        if !exists, store.canEdit {
            let title = frame.visibleStream?.stars.first { $0.id == starID }?.title ?? ""
            let trimmed = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            let right = BoardGeometry.bounds(of: store.elements.filter { !$0.isDeleted })?.maxX
            let origin = CGPoint(x: Double(right ?? -Self.starGap) + Self.starGap, y: 0)
            let section = BoardFactory.frame(rect: CGRect(origin: origin, size: Self.starSize),
                                             name: trimmed.isEmpty ? "Star" : trimmed, ids: store.ids)
                .copy(id: sectionID)
            store.edit { elements in
                elements.removeAll { $0.id == sectionID }
                elements.append(section)
            }
        }
        fit(store) { $0.id == sectionID }
    }

    private func focusScreen(_ screenID: String, in store: BoardStore) {
        let link = BoardFactory.screenLinkPrefix + "ds-" + screenID.lowercased()
        fit(store) { $0.kind == .embeddable && $0.link == link }
    }

    private func fit(_ store: BoardStore, to matches: (BoardElement) -> Bool) {
        guard let element = store.elements.first(where: { !$0.isDeleted && matches($0) }) else { return }
        store.camera = BoardCamera.fitting(BoardGeometry.bounds(of: element), in: store.viewSize, maxZoom: 1)
    }

    /// `ds-<uuid>` frames show the design screen's picture. Board-only screens come in Part 2.
    private func screenImage(for boardScreenID: String) -> NSImage? {
        let prefix = "ds-"
        guard boardScreenID.hasPrefix(prefix) else { return nil }
        let designID = boardScreenID.dropFirst(prefix.count).lowercased()
        guard let screen = frame.visibleStream?.screens.first(where: { $0.id.lowercased() == designID }) else {
            return nil
        }
        return ScreenCardStore.shared.image(for: screen)
    }
}
