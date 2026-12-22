import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI
import UniformTypeIdentifiers

/// The native Canvas board.
struct NativeCanvasView: View {
    private static let maxBytes = 20_000_000
    private static let acceptedImageTypes: [(UTType, String)] = [
        (.png, "image/png"),
        (.jpeg, "image/jpeg"),
        (.gif, "image/gif"),
        (.webP, "image/webp"),
        (.heic, "image/heic"),
        (.heif, "image/heif"),
    ]

    let store: BoardStore
    let images: BoardImages
    /// A sleeping screen's picture, by the screen's id and its frame's size on the board.
    let screenPicture: (String, CGSize) -> SleepingScreen
    /// Changes whenever a sleeping picture does, so reading it in `body` makes the board redraw.
    let picturesVersion: () -> Int
    /// The same frame the host already owns. Send and build previews both use it.
    let frame: FrameModel
    @State private var interaction: BoardInteraction
    @State private var live: LiveScreenHost
    /// The flow card flashed after one of its screens was saved.
    @State private var highlightedCardID: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        store: BoardStore, images: BoardImages, engine: any LiveEngine, frame: FrameModel,
        screenPicture: @escaping (String, CGSize) -> SleepingScreen, picturesVersion: @escaping () -> Int,
        onStill: @escaping @MainActor (_ boardScreenID: String, _ html: String, _ loadedVersionID: String?) -> Void = { _, _, _ in }
    ) {
        self.store = store
        self.images = images
        self.screenPicture = screenPicture
        self.picturesVersion = picturesVersion
        self.frame = frame
        let live = LiveScreenHost(store: store, engine: engine)
        live.onStill = onStill
        live.screens = { [weak frame] in frame?.visibleStream?.screens ?? [] }
        live.flows = { [weak frame] in frame?.visibleStream?.flows ?? [] }
        live.flowHome = { [weak frame] element in
            FlowCards.shownBoardScreenID(of: element, flows: frame?.visibleStream?.flows ?? [],
                                         screens: frame?.visibleStream?.screens ?? [])
        }
        let interaction = BoardInteraction(store: store)
        interaction.onOpenScreen = { [weak live] id in live?.use(id) }
        interaction.onEditScreen = { [weak live] id in live?.edit(id) }
        interaction.onEscape = { [weak live] in live?.sleep() }
        _live = State(initialValue: live)
        _interaction = State(initialValue: interaction)
    }

    var body: some View {
        let _ = loadedPictures
        let _ = bindWheel()
        HStack(spacing: 0) {
            board
            InspectorDock(store: store, interaction: interaction, liveSession: live.session, frame: frame)
        }
        .task(id: store.roomID) { await store.open() }
        .onChange(of: store.selection) { live.closeIfDeselected(store.selection) }
        .onChange(of: screenVersionKey) { refreshLivePages() }
        .onChange(of: frame.promotedScreen?.requestID) {
            refreshLivePages()
            revealPromoted()
        }
        .onDisappear {
            store.cancelPendingDelete()
            Task { await store.flushSave() }
            live.sleep()
        }
    }

    /// The board and everything drawn over it. Its size is the board's view size, so the dock never covers it.
    private var board: some View {
        ZStack {
            Canvas(rendersAsynchronously: false) { context, size in
                renderer.draw(store.elements, selection: store.selection, marquee: store.marquee,
                              editingTextID: store.editingTextID, in: &context, size: size)
            }
            .accessibilityLabel("Canvas")
            BoardEventCatcher(interaction: interaction)
            // Above the catcher so headers, map screens and chips take clicks; below the live page.
            FlowCardLayer(store: store, live: live, flows: frame.visibleStream?.flows ?? [],
                          screens: frame.visibleStream?.screens ?? [], screenPicture: screenPicture, frame: frame,
                          highlightedCardID: highlightedCardID)
            // Above the catcher, but the page only accepts clicks inside its frame.
            // A hop keeps every page mounted: the one on screen stays up, the next one paints
            // out of sight, then they cross-fade. The sleeping picture never shows in between.
            livePages
            if live.incoming == nil, let session = live.session, wakeStage(of: session).showsOpeningHint,
               let fit = liveFrame(for: session) {
                LiveOpeningHint()
                    .position(x: fit.page.midX, y: fit.page.midY)
                    .allowsHitTesting(false)
            }
            ScreenPlayLayer(store: store, live: live, screens: frame.visibleStream?.screens ?? [])
            BoardTextEditor(store: store, interaction: interaction)
            BoardChrome(store: store, interaction: interaction, onImage: pickImage, frame: frame, onPlayApp: wholeAppPlay)
            StarPreviewLayer(store: store, frame: frame)
            FlowDeleteCover(store: store, frame: frame)
        }
        .background(OrionColorRole.canvas.resolve(in: scheme))
        .clipped()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            store.viewSize = size
            fitIfNeeded()
        }
        .onChange(of: store.needsInitialFit) { fitIfNeeded() }
        .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers, location in
            receive(providers, at: location)
        }
        .onPasteCommand(of: [.image, .png, .tiff, .fileURL]) { providers in
            receive(providers, at: CGPoint(x: store.viewSize.width / 2, y: store.viewSize.height / 2))
        }
    }

    /// Asks for each library picture during body, so a fetch that finishes later redraws the board.
    /// The sleeping screens' pictures are read through their version for the same reason.
    private var loadedPictures: Int {
        var found = picturesVersion()
        for element in store.elements {
            if let id = element.customData?["orionLibraryItemId"]?.stringValue, images.image(for: id) != nil { found += 1 }
        }
        return found
    }

    /// The live pages, back to front. Hidden ones stay mounted so they can paint before they're shown.
    private var livePages: some View {
        let front = live.session.map { ObjectIdentifier($0) }
        return ZStack {
            if let session = live.session, live.pageSize != nil, let fit = liveFrame(for: session) {
                // A screen of another shape sits in the middle of the box; the rest is plain canvas.
                Rectangle()
                    .fill(OrionColorRole.canvas.resolve(in: scheme))
                    .frame(width: fit.box.width, height: fit.box.height)
                    .position(x: fit.box.midX, y: fit.box.midY)
                    .allowsHitTesting(false)
            }
            ForEach(live.mountedPages, id: \.viewID) { session in
                livePage(session, front: front)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func livePage(_ session: LiveScreenSession, front token: ObjectIdentifier?) -> some View {
        let isFront = live.session === session
        let fadingOut = live.retiring === session && session.hasPainted
        let stage = wakeStage(of: session)
        // The page leaving stays opaque in its web view so the cross-fade has something to fade.
        // Everything else stays see-through until it is the page on screen and has painted.
        let showsPage = isFront ? stage.showsLivePage : fadingOut
        return ZStack {
            if let fit = liveFrame(for: session) {
                LiveScreenView(
                    document: session.document, loadID: session.loadID, zoom: fit.zoom,
                    commands: session.hostCommands, box: fit.page, state: session.state,
                    showsPage: showsPage, focus: NSColor(OrionColorRole.focus.resolve(in: scheme)),
                    session: session, passThrough: interaction.handleZones(),
                    interactive: isFront && live.incoming == nil,
                    notice: isFront ? (live.navigationError ?? "") : "",
                    forwardWheel: { event, point in interaction.takeWheel(event, at: point) },
                    onDoubleClick: { live.use(session.elementID) })
                    .opacity(isFront ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: OrionMotion.quick), value: token)
                    .allowsHitTesting(isFront)
                if isFront, live.navigating {
                    // Inside the page, clear of the selection outline, which is the same colour.
                    let inset = OrionSize.focusBorder * 2
                    PlayProgressBar()
                        .frame(width: max(fit.page.width - inset * 2, 0), height: OrionSize.focusBorder * 1.5)
                        .position(x: fit.page.midX, y: fit.page.minY + inset)
                        .allowsHitTesting(false)
                    PlayLoadingPill()
                        .position(x: fit.page.midX, y: fit.page.midY)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Where the frame is in waking up. The picture stays in front until the page has painted.
    private func wakeStage(of session: LiveScreenSession) -> LiveWakeStage {
        var failed = false
        var stuck = false
        switch session.state {
        case .failed: failed = true
        case .stuck: stuck = true
        case .opening, .live: break
        }
        return LiveWakeStage.stage(
            opening: session.state == .opening, failed: failed, stuck: stuck,
            hasDocument: !session.document.isEmpty, painted: session.hasPainted)
    }

    /// Tells the wheel what the pointer is over, so a pinch on a design still zooms the canvas.
    /// The closure keeps the store and the host, not this view, so it doesn't pin the board in memory.
    private func bindWheel() {
        let store = store
        let live = live
        let frame = frame
        interaction.pointerSurface = { point in
            Self.surface(at: point, store: store, live: live, frame: frame)
        }
    }

    /// A playing live page is the only place a plain scroll stays in the page. A screen or flow card
    /// under the pointer still pans or zooms the canvas.
    private static func surface(
        at point: CGPoint, store: BoardStore, live: LiveScreenHost, frame: FrameModel
    ) -> (under: CanvasPointerUnder, playing: Bool) {
        if let session = live.session, let fit = placement(of: session, store: store, frame: frame), fit.page.contains(point) {
            return (.livePage, session.usingIt)
        }
        let scene = store.camera.toScene(point)
        guard let hit = BoardGeometry.topmostHit(scene, in: store.elements, tolerance: 0),
              let element = store.document.element(id: hit) else {
            return (.canvas, false)
        }
        if FlowCardState(element: element) != nil { return (.flowCard, false) }
        if BoardFactory.screenID(fromLink: element.link) != nil { return (.screen, false) }
        return (.canvas, false)
    }

    /// The element's box and the live page's place in it, in view points, so the page moves and scales
    /// with the camera. A page of another shape is letterboxed, and its zoom keeps its own CSS width.
    /// On an open flow map the page sits on the screen it shows, so the rest of the map stays clickable.
    private func liveFrame(for session: LiveScreenSession) -> (box: CGRect, page: CGRect, zoom: CGFloat)? {
        Self.placement(of: session, store: store, frame: frame)
    }

    private static func placement(
        of session: LiveScreenSession, store: BoardStore, frame: FrameModel
    ) -> (box: CGRect, page: CGRect, zoom: CGFloat)? {
        guard let element = store.document.element(id: session.elementID), !element.isDeleted else { return nil }
        let screens = frame.visibleStream?.screens ?? []
        let flows = frame.visibleStream?.flows ?? []
        let size = LiveScreenHost.pageSize(of: session.boardScreenID, in: element, screens: screens)
        if let node = nodeFrame(of: session, element: element, store: store, flows: flows, screens: screens) {
            guard let size, size.width > 0 else { return (node, node, CGFloat(store.camera.zoom)) }
            return (node, node, node.width / size.width)
        }
        let box = store.camera.toView(BoardGeometry.box(of: element))
        guard box.width >= 1, box.height >= 1 else { return nil }
        guard let size, size.width > 0 else { return (box, box, CGFloat(store.camera.zoom)) }
        let page = ScreenPlayRoute.letterbox(size, in: box)
        return (box, page, page.width / size.width)
    }

    /// The open map's node for this session, in view points. Nil when the card is folded or the
    /// screen isn't one of the map's nodes.
    private static func nodeFrame(
        of session: LiveScreenSession, element: BoardElement, store: BoardStore, flows: [StreamFlow], screens: [StreamScreen]
    ) -> CGRect? {
        guard let state = FlowCardState(element: element), state.expanded,
              let flow = FlowCards.flow(for: element, flows: flows, screens: screens),
              let map = FlowCards.map(for: element, flow: flow),
              let node = map.nodes.first(where: { box in
                  guard let item = flow.nodes.first(where: { $0.key == box.key }) else { return false }
                  return PrototypeFlow.boardScreenID(for: item) == session.boardScreenID
              }) else { return nil }
        let scene = CGRect(
            x: element.x + node.rect.minX, y: element.y + node.rect.minY,
            width: node.rect.width, height: node.rect.height)
        let view = store.camera.toView(scene)
        guard view.width >= 1, view.height >= 1 else { return nil }
        return view
    }

    private var renderer: BoardRenderer {
        BoardRenderer(
            camera: store.camera, dark: scheme == .dark, screenPicture: screenPicture, libraryImage: images.image(for:),
            textColor: OrionColorRole.textPrimary.resolve(in: scheme),
            gridColor: OrionColorRole.border.resolve(in: scheme),
            selectionColor: OrionColorRole.selection.resolve(in: scheme),
            flowScreen: { [frame] element in
                FlowCards.shownBoardScreenID(of: element, flows: frame.visibleStream?.flows ?? [],
                                             screens: frame.visibleStream?.screens ?? [])
            }
        )
    }

    /// Play whole app: the entry screen of the flow nobody links into, played in that flow's card.
    private var wholeAppPlay: (() -> Void)? {
        let flows = frame.visibleStream?.flows ?? []
        let screens = frame.visibleStream?.screens ?? []
        guard let entry = FlowHandoff.wholeAppEntry(flows: flows, screens: screens) else { return nil }
        guard let element = store.elements.first(where: { element in
            guard !element.isDeleted, let state = FlowCardState(element: element) else { return false }
            return state.flowID.lowercased() == entry.flowID.lowercased()
        }) else { return nil }
        let elementID = element.id
        let boardID = entry.boardScreenID
        return { live.use(elementID, on: boardID) }
    }

    /// Changes when a design screen's version does, so an open page of the old version is reloaded.
    private var screenVersionKey: String {
        frame.visibleStream?.screens
            .map { "\($0.id.lowercased()):\($0.versionID ?? "")" }
            .sorted()
            .joined(separator: ",") ?? ""
    }

    private var versionPages: [DesignVersionRefresh.Page] {
        var pages: [DesignVersionRefresh.Page] = []
        func add(_ page: LiveScreenSession?) {
            guard let page else { return }
            pages.append(contentsOf: page.versionPages)
        }
        add(live.session)
        add(live.incoming)
        for page in live.prepared { add(page) }
        return pages
    }

    /// Reloads any open page whose loaded version is no longer the stream's.
    private func refreshLivePages() {
        let screens = frame.visibleStream?.screens ?? []
        let flows = frame.visibleStream?.flows ?? []
        let pages = versionPages
        var reopen: [String] = []
        for screen in screens {
            guard let version = screen.versionID else { continue }
            let decision = DesignVersionRefresh.decide(
                screenID: screen.id, versionID: version, screens: screens, flows: flows,
                elements: store.elements, pages: pages)
            reopen.append(contentsOf: decision.reopen)
        }
        live.reopenStalePages(reopen)
    }

    /// Shows the edited screen on its folded card and flashes the card. An open map stays open.
    private func revealPromoted() {
        guard let notice = frame.promotedScreen, notice.reveal, notice.roomID == store.roomID else { return }
        let screens = frame.visibleStream?.screens ?? []
        let decision = DesignVersionRefresh.decide(
            screenID: notice.screenID, versionID: notice.versionID, screens: screens,
            flows: frame.visibleStream?.flows ?? [], elements: store.elements, pages: versionPages)
        if let reveal = decision.reveal, reveal.changeShown {
            store.edit { FlowCardShift.show(reveal.key, cardID: reveal.cardID, in: &$0, ids: store.ids) }
        }
        highlightedCardID = decision.highlightCardID
        let token = notice.requestID
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard frame.promotedScreen?.requestID == token else { return }
            highlightedCardID = nil
        }
    }

    private func fitIfNeeded() {
        guard store.needsInitialFit, store.viewSize.width > 0 else { return }
        store.fitAll()
        store.didFit()
    }

    /// True when the drop offers an image or a file. The picture lands at `viewPoint` in scene space.
    @discardableResult
    private func receive(_ providers: [NSItemProvider], at viewPoint: CGPoint) -> Bool {
        let scene = store.camera.toScene(viewPoint)
        Task { await place(providers, at: scene) }
        return providers.contains { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
                || provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
    }

    private func place(_ providers: [NSItemProvider], at scene: CGPoint) async {
        for provider in providers {
            guard let payload = await payload(from: provider) else { continue }
            _ = await images.place(payload.data, mimeType: payload.mime, at: scene, in: store)
        }
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        Task { @MainActor in
            guard await panel.begin() == .OK, let url = panel.url else { return }
            let scene = store.camera.toScene(CGPoint(x: store.viewSize.width / 2, y: store.viewSize.height / 2))
            await placeFile(url, at: scene)
        }
    }

    private func placeFile(_ url: URL, at scene: CGPoint) async {
        guard !url.hasDirectoryPath else { return }
        if let mime = Self.mimeType(of: url), let data = read(url) {
            _ = await images.place(data, mimeType: mime, at: scene, in: store)
            return
        }
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              let data = read(url), let png = pngData(from: data) else { return }
        _ = await images.place(png, mimeType: "image/png", at: scene, in: store)
    }

    private func payload(from provider: NSItemProvider) async -> (data: Data, mime: String)? {
        if let image = await loadAccepted(provider) { return image }
        if let url = await fileURL(from: provider) {
            if let mime = Self.mimeType(of: url), let data = read(url) { return (data, mime) }
            // A named file that isn't png, jpeg, gif, webp or heic stays off the board.
            if !url.pathExtension.isEmpty { return nil }
        }
        return await loadTranscoded(provider)
    }

    private func loadAccepted(_ provider: NSItemProvider) async -> (data: Data, mime: String)? {
        for (type, mime) in Self.acceptedImageTypes where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            if let data = await loadData(from: provider, typeIdentifier: type.identifier), !data.isEmpty {
                return (data, mime)
            }
        }
        return nil
    }

    /// Pasteboard TIFF (and any other bitmap) becomes PNG, which the board accepts.
    private func loadTranscoded(_ provider: NSItemProvider) async -> (data: Data, mime: String)? {
        for type in [UTType.tiff, UTType.image] where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            guard let data = await loadData(from: provider, typeIdentifier: type.identifier),
                  let png = pngData(from: data), !png.isEmpty else { continue }
            return (png, "image/png")
        }
        return nil
    }

    private func fileURL(from provider: NSItemProvider) async -> URL? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
              let data = await loadData(from: provider, typeIdentifier: UTType.fileURL.identifier),
              let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else { return nil }
        return url
    }

    /// `NSItemProvider` only offers a completion handler here. The continuation resumes on whatever thread it calls.
    private func loadData(from provider: NSItemProvider, typeIdentifier: String) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func mimeType(of url: URL) -> String? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        if type.conforms(to: .png) { return "image/png" }
        if type.conforms(to: .jpeg) { return "image/jpeg" }
        if type.conforms(to: .gif) { return "image/gif" }
        if type.conforms(to: .webP) { return "image/webp" }
        if type.conforms(to: .heic) { return "image/heic" }
        if type.conforms(to: .heif) { return "image/heif" }
        return nil
    }

    private func read(_ url: URL) -> Data? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > Self.maxBytes { return nil }
        return try? Data(contentsOf: url)
    }

    private func pngData(from data: Data) -> Data? {
        guard let image = NSImage(data: data), let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
