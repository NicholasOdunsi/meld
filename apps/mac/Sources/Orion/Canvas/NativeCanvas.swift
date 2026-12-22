import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The switch between the Mac-drawn Canvas and the web one. On until the person turns it off.
enum NativeCanvas {
    static let defaultsKey = "orion.nativeCanvas"

    @MainActor
    static func boardSource(page: any BoardSource) -> BoardHTTPSource {
        let baseURL = AppConfig.baseURL(info: Bundle.main.infoDictionary, defaults: .standard)
        return BoardHTTPSource(http: CanvasHTTP(baseURL: baseURL), page: page)
    }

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
                screenPicture: { screenPicture(for: $0, size: $1, in: store) },
                picturesVersion: { screenPictures.version &+ ScreenCardStore.shared.images.count },
                onStill: { keepStill($1, for: $0, loadedVersionID: $2, in: store) }
            )
            // A new room is a new board, with its own pointer state.
            .id(roomID)
            .task(id: roomID) {
                // Start WebKit while the board is opening, before the first Play.
                await frame.localCompiler.probe?.value
                guard !Task.isCancelled, frame.visibleStream?.roomID == roomID else { return }
                _ = frame.localCompiler.page(for: frame, roomID: roomID)
            }
            .onChange(of: focusKey(for: store), initial: true) { focus(store) }
            .onChange(of: frame.promotedScreen?.requestID) { forgetPromotedPicture() }
            .onChange(of: designKey(for: store), initial: true) { placeMissingDesigns(in: store) }
            .onChange(of: siteFlowKey(for: store), initial: true) { placeSiteFlows(in: store) }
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
        let flows = frame.visibleStream?.flows
            .map { "\($0.id):\($0.status.rawValue)" }
            .joined(separator: ",") ?? ""
        return "\(store.roomID)|\(ready)|\(screens)|\(flows)"
    }

    /// The website places every built design that isn't on the board yet. With the
    /// native board on, that page isn't mounted, so the Mac does it.
    private func placeMissingDesigns(in store: BoardStore) {
        if let stream = frame.visibleStream, stream.roomID == store.roomID {
            store.noteServerLive(BoardDesignItems(
                screenIDs: Set(stream.screens.map { $0.id.lowercased() }),
                flowIDs: Set(stream.flows.map { $0.id.lowercased() })))
        }
        guard store.load == .ready, store.canEdit else { return }
        let added = BoardScreenFrames.missing(
            screens: frame.visibleStream?.screens ?? [], elements: store.elements, ids: store.ids,
            flows: frame.visibleStream?.flows ?? [])
            // A screen or flow removed from this board stays removed, even before the stream drops it.
            .filter { !store.isDismissed($0) }
        guard !added.isEmpty else { return }
        store.place { $0.append(contentsOf: added) }
    }

    /// Changes when a Star's site flows arrive, or a Star area's site starts running.
    private func siteFlowKey(for store: BoardStore) -> String {
        let flows = frame.visibleStream?.flows
            .filter { $0.kind == .site }
            .map { "\($0.id):\($0.starID ?? "")" }
            .joined(separator: ",") ?? ""
        let running = frame.visibleStream?.stars
            .filter { frame.buildPreview.runningURL(for: $0.id) != nil }
            .map(\.id)
            .joined(separator: ",") ?? ""
        return "\(store.roomID)|\(store.load == .ready)|\(flows)|\(running)"
    }

    /// The first time a Star's site runs in its area, read its code into flows. Once a Star
    /// has site flows, its area is replaced in place by one card per flow.
    private func placeSiteFlows(in store: BoardStore) {
        guard store.load == .ready, store.canEdit, let stream = frame.visibleStream else { return }
        let sections = Set(store.elements.filter { $0.kind == .frame && !$0.isDeleted }.compactMap { starSectionTaskID($0.id) })
        for star in stream.stars where sections.contains(star.id.lowercased()) && frame.buildPreview.runningURL(for: star.id) != nil {
            frame.siteFlowMapper.startIfNeeded(starID: star.id, frame: frame)
        }
        let siteFlows = stream.flows.filter { $0.kind == .site }
        let stars = Set(siteFlows.compactMap { $0.starID?.lowercased() })
        for star in stars.sorted() {
            let ids = siteFlows.filter { $0.starID?.lowercased() == star && !store.isDismissed(flowID: $0.id) }.map(\.id)
            guard let next = SiteFlowPlacement.place(starID: star, flowIDs: ids, elements: store.elements, ids: store.ids)
            else { continue }
            store.place { $0 = next }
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
        // A mapped site lives in its flow cards, not its old area: fit those and don't add an area back.
        let star = starID.lowercased()
        let flowIDs = frame.visibleStream?.flows.filter { $0.kind == .site && $0.starID?.lowercased() == star }.map(\.id) ?? []
        if let cards = BoardGeometry.bounds(of: SiteFlowPlacement.cards(flowIDs: flowIDs, elements: store.elements)) {
            store.camera = BoardCamera.fitting(cards, in: store.viewSize, maxZoom: 1)
            return
        }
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

    /// Fits the screen's own frame, or the card of the flow it belongs to.
    private func focusScreen(_ screenID: String, in store: BoardStore) {
        guard let element = BoardScreenFrames.element(
            showing: screenID, elements: store.elements, screens: frame.visibleStream?.screens ?? [],
            flows: frame.visibleStream?.flows ?? []) else { return }
        fit(store) { $0.id == element.id }
    }

    private func fit(_ store: BoardStore, to matches: (BoardElement) -> Bool) {
        guard let element = store.elements.first(where: { !$0.isDeleted && matches($0) }) else { return }
        store.camera = BoardCamera.fitting(BoardGeometry.bounds(of: element), in: store.viewSize, maxZoom: 1)
    }

    /// How long a design screen waits for the web page's own picture before the Mac draws it.
    private static let cardGrace = Duration.milliseconds(1500)

    /// What a sleeping screen frame draws. In order: a picture already made for this version (or
    /// taken from the screen while it was awake), the picture the web page prepared, then one the
    /// Mac makes itself. Pasted and React screens have no web picture, so the Mac draws those.
    private func screenPicture(for boardScreenID: String, size: CGSize, in store: BoardStore) -> SleepingScreen {
        let prefix = "ds-"
        if boardScreenID.hasPrefix(prefix) {
            return designPicture(for: boardScreenID, size: size, in: store)
        }
        guard let screen = store.document.screens.first(where: { $0.id == boardScreenID }) else { return .unavailable }
        return screenPictures.screen(
            frame: boardScreenID, roomID: store.roomID, revision: "r\(screen.rev)", size: size, source: .html(screen.html))
    }

    private func designPicture(for boardScreenID: String, size: CGSize, in store: BoardStore) -> SleepingScreen {
        let designID = String(boardScreenID.dropFirst("ds-".count)).lowercased()
        let screen = frame.visibleStream?.screens.first { $0.id.lowercased() == designID }
        let roomID = store.roomID
        let known = screenPictures.screen(
            frame: boardScreenID, roomID: roomID, revision: screen?.versionID, size: size, source: nil)
        if known.phase == .ready { return known }
        if let screen, let card = ScreenCardStore.shared.image(for: screen) {
            return SleepingScreen(image: card, phase: .ready)
        }
        guard let screen else {
            // Before the stream has loaded, the screen may still turn up. After, it's gone.
            return frame.visibleStream == nil || known.image != nil ? known : .unavailable
        }
        guard screen.state != .failed else { return known.image == nil ? .unavailable : known }
        guard screen.state == .built, screen.versionID != nil else { return known }
        let engine = frame
        return screenPictures.screen(
            frame: boardScreenID, roomID: roomID, revision: screen.versionID, size: size,
            source: .live { size in
                try? await Task.sleep(for: Self.cardGrace)
                if let card = ScreenCardStore.shared.image(for: screen) { return card }
                return await Self.renderLive(engine: engine, roomID: roomID, boardScreenID: boardScreenID, size: size)
            })
    }

    /// Opens the screen in the engine, draws it once, and closes it again. Nothing is saved.
    private static func renderLive(engine: any LiveEngine, roomID: String, boardScreenID: String, size: CGSize) async -> NSImage? {
        let opened = await engine.liveOpen(roomID: roomID, boardScreenID: boardScreenID, boardHTML: nil)
        guard case .ok(let session, let document?, _, _, _, _, _, _) = opened else { return nil }
        let image = await ScreenSnapshotter.renderLive(document: document, size: size)
        _ = await engine.liveClose(session: session)
        return image
    }

    /// Drops the picture of a screen that was just saved, so the card cannot keep the previous version.
    private func forgetPromotedPicture() {
        guard let notice = frame.promotedScreen, notice.roomID == frame.visibleStream?.roomID else { return }
        screenPictures.forget(frame: DesignVersionRefresh.boardScreenID(for: notice.screenID))
    }

    /// The live screen's page, as it was when last looked at. It becomes the sleeping picture.
    /// A page that loaded an older version does not get stored as the picture of the version now current.
    private func keepStill(_ html: String, for boardScreenID: String, loadedVersionID: String?, in store: BoardStore) {
        let size = frameSize(of: boardScreenID, in: store)
        let revision: String?
        if boardScreenID.hasPrefix("ds-") {
            let designID = String(boardScreenID.dropFirst("ds-".count)).lowercased()
            revision = frame.visibleStream?.screens.first { $0.id.lowercased() == designID }?.versionID
            if let loadedVersionID {
                guard loadedVersionID.lowercased() == revision?.lowercased() else { return }
            } else if revision != nil {
                return
            }
        } else {
            revision = store.document.screens.first { $0.id == boardScreenID }.map { "r\($0.rev)" }
        }
        let roomID = store.roomID
        Task { await screenPictures.adopt(html: html, frame: boardScreenID, roomID: roomID, revision: revision, size: size) }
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

    /// New frames for built screens, and one folded card per stored design flow. A screen that belongs to
    /// a flow gets no frame of its own. A card waits until its flow's start screen is built, so it can
    /// take that screen's size. A flow stored as `failed` still gets its card once that start screen exists.
    static func missing(screens: [StreamScreen], elements: [BoardElement], ids: BoardIDs,
                        flows: [StreamFlow] = []) -> [BoardElement] {
        let live = elements.filter { !$0.isDeleted }
        let embeds = live.filter { $0.kind == .embeddable }
        let present = Set(embeds.compactMap { BoardFactory.screenID(fromLink: $0.link) })
        let cards = Set(embeds.compactMap { BoardFactory.flowID(fromLink: $0.link) })
        let designFlows = flows.filter { $0.kind == .design }
        let inFlows = Set(designFlows.flatMap { $0.plan.screens.map(\.key) })
        var right = BoardGeometry.bounds(of: live)?.maxX
        var added: [BoardElement] = []
        for screen in screens where screen.state == .built {
            if let key = screen.screenKey, inFlows.contains(key) { continue }
            let boardID = "ds-" + screen.id.lowercased()
            guard BoardFactory.screenID(fromLink: BoardFactory.screenLinkPrefix + boardID) == boardID,
                  !present.contains(boardID) else { continue }
            let size = size(for: screen.formFactor)
            let origin = CGPoint(x: Double(right ?? -gap) + gap, y: 0)
            added.append(BoardFactory.screenFrame(screenID: boardID, rect: CGRect(origin: origin, size: size), ids: ids))
            right = origin.x + size.width
        }
        for flow in designFlows where !cards.contains(flow.id) {
            guard let startKey = flow.plan.screens.first(where: { $0.role == .main })?.key,
                  let start = screens.first(where: { $0.state == .built && $0.screenKey == startKey }) else { continue }
            let size = size(for: start.formFactor)
            let origin = CGPoint(x: Double(right ?? -gap) + gap, y: 0)
            added.append(BoardFactory.flowCard(flowID: flow.id, rect: CGRect(origin: origin, size: size), ids: ids))
            right = origin.x + size.width
        }
        return added
    }

    /// The element that shows a design screen: its own frame, or else the card of the flow it belongs to.
    static func element(showing screenID: String, elements: [BoardElement], screens: [StreamScreen],
                        flows: [StreamFlow]) -> BoardElement? {
        let id = screenID.lowercased()
        let link = BoardFactory.screenLinkPrefix + "ds-" + id
        let live = elements.filter { !$0.isDeleted && $0.kind == .embeddable }
        if let frame = live.first(where: { $0.link == link }) { return frame }
        guard let key = screens.first(where: { $0.id.lowercased() == id })?.screenKey,
              let flow = flows.first(where: { $0.kind == .design && $0.plan.screens.contains { $0.key == key } })
        else { return nil }
        return live.first { BoardFactory.flowID(fromLink: $0.link) == flow.id }
    }
}
