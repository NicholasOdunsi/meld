import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The switch between the Mac-drawn Canvas and the web one. On until the person turns it off.
enum NativeCanvas {
    static let defaultsKey = "orion.nativeCanvas"

    /// True when the key was never set. A stored false stays false, and a stored true stays true.
    /// `bool(forKey:)` is false for a missing key, so a missing object is the new default. Tests
    /// never call `register`, and a value saved in Settings still wins over that default.
    static var isOn: Bool {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: defaultsKey) != nil else { return true }
        return defaults.bool(forKey: defaultsKey)
    }
}

/// The native board for the project's open chat. Moves the camera to the Star or
/// screen the frame asks for, once the board has loaded.
struct NativeCanvasHost: View {
    private static let starSize = CGSize(width: 960, height: 640)
    /// Same gap the web leaves before a new Star area (`nextFramePosition`).
    private static let starGap = 80.0

    let frame: FrameModel
    @State private var screenPictures = BoardScreenPictures()
    @Environment(\.colorScheme) private var scheme

    init(frame: FrameModel) {
        self.frame = frame
    }

    var body: some View {
        if let roomID = frame.visibleStream?.roomID {
            let store = frame.boardStore(for: roomID)
            NativeCanvasView(
                store: store, images: frame.boardImages, engine: frame, frame: frame,
                screenImage: { screenImage(for: $0, in: store) }
            )
            // A new room is a new board, with its own pointer state.
            .id(roomID)
            .onChange(of: focusKey(for: store), initial: true) { focus(store) }
            .onChange(of: designKey(for: store), initial: true) { placeMissingDesigns(in: store) }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(OrionColorRole.canvas.resolve(in: scheme))
        }
    }

    /// Changes when a built design appears, so a screen Waly just finished gets a frame.
    private func designKey(for store: BoardStore) -> String {
        let ready = store.load == .ready
        let screens = frame.visibleStream?.screens
            .map { "\($0.id):\($0.state.rawValue):\($0.formFactor)" }
            .joined(separator: ",") ?? ""
        return "\(store.roomID)|\(ready)|\(screens)"
    }

    /// The website places every built design that isn't on the board yet. With the
    /// native board on, that page isn't mounted, so the Mac does it.
    private func placeMissingDesigns(in store: BoardStore) {
        guard store.load == .ready, store.canEdit else { return }
        let added = BoardScreenFrames.missing(
            screens: frame.visibleStream?.screens ?? [], elements: store.elements, ids: store.ids)
        guard !added.isEmpty else { return }
        store.edit { $0.append(contentsOf: added) }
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

    /// `ds-<uuid>` frames show the design screen's picture. Other frames are board-only screens.
    private func screenImage(for boardScreenID: String, in store: BoardStore) -> NSImage? {
        let prefix = "ds-"
        if boardScreenID.hasPrefix(prefix) {
            let designID = String(boardScreenID.dropFirst(prefix.count)).lowercased()
            guard let screen = frame.visibleStream?.screens.first(where: { $0.id.lowercased() == designID }) else {
                return nil
            }
            return ScreenCardStore.shared.image(for: screen)
        }
        guard let screen = store.document.screens.first(where: { $0.id == boardScreenID }) else { return nil }
        return screenPictures.image(for: screen, renderedAt: frameSize(of: boardScreenID, in: store))
    }

    private func frameSize(of boardScreenID: String, in store: BoardStore) -> CGSize {
        let link = BoardFactory.screenLinkPrefix + boardScreenID
        guard let element = store.elements.first(where: { !$0.isDeleted && $0.kind == .embeddable && $0.link == link }) else {
            return CGSize(width: 1280, height: 800)
        }
        let box = BoardGeometry.box(of: element)
        guard box.width >= 1, box.height >= 1 else { return CGSize(width: 1280, height: 800) }
        return box.size
    }
}

/// Frames for built designs that the board doesn't have yet, placed the way the website does.
enum BoardScreenFrames {
    static let gap = 80.0

    /// `frameSizeForFormFactor` on the website. The card thumbnail uses different numbers.
    static func size(for formFactor: String) -> CGSize {
        switch formFactor {
        case "mobile": CGSize(width: 390, height: 844)
        case "tablet": CGSize(width: 834, height: 1112)
        default: CGSize(width: 1280, height: 832)
        }
    }

    static func missing(screens: [StreamScreen], elements: [BoardElement], ids: BoardIDs) -> [BoardElement] {
        let present = Set(elements.filter { !$0.isDeleted && $0.kind == .embeddable }
            .compactMap { BoardFactory.screenID(fromLink: $0.link) })
        var right = BoardGeometry.bounds(of: elements.filter { !$0.isDeleted })?.maxX
        var added: [BoardElement] = []
        for screen in screens where screen.state == .built {
            let boardID = "ds-" + screen.id.lowercased()
            guard BoardFactory.screenID(fromLink: BoardFactory.screenLinkPrefix + boardID) == boardID,
                  !present.contains(boardID) else { continue }
            let size = size(for: screen.formFactor)
            let origin = CGPoint(x: Double(right ?? -gap) + gap, y: 0)
            added.append(BoardFactory.screenFrame(screenID: boardID, rect: CGRect(origin: origin, size: size), ids: ids))
            right = origin.x + size.width
        }
        return added
    }
}
