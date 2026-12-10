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
    let screenImage: (String) -> NSImage?
    /// The same frame the host already owns. Send and build previews both use it.
    let frame: FrameModel
    @State private var interaction: BoardInteraction
    @State private var live: LiveScreenHost
    @Environment(\.colorScheme) private var scheme

    init(store: BoardStore, images: BoardImages, engine: any LiveEngine, frame: FrameModel, screenImage: @escaping (String) -> NSImage?) {
        self.store = store
        self.images = images
        self.screenImage = screenImage
        self.frame = frame
        let live = LiveScreenHost(store: store, engine: engine)
        let interaction = BoardInteraction(store: store)
        interaction.onOpenScreen = { [weak live] id in live?.open(id) }
        _live = State(initialValue: live)
        _interaction = State(initialValue: interaction)
    }

    var body: some View {
        let _ = loadedPictures
        HStack(spacing: 0) {
            board
            InspectorDock(store: store, interaction: interaction, liveSession: live.session, frame: frame)
        }
        .task(id: store.roomID) { await store.open() }
        .onChange(of: store.selection) { live.closeIfDeselected(store.selection) }
        .onDisappear {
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
            // Above the catcher, but the page only accepts clicks inside its frame.
            if let session = live.session, let box = liveBox(for: session) {
                LiveScreenView(
                    document: session.document, loadID: session.loadID, zoom: CGFloat(store.camera.zoom),
                    commands: session.hostCommands, box: box, state: session.state, usingIt: session.usingIt,
                    focus: NSColor(OrionColorRole.focus.resolve(in: scheme)), session: session,
                    passThrough: interaction.handleZones())
            }
            BoardTextEditor(store: store, interaction: interaction)
            BoardChrome(store: store, interaction: interaction, onImage: pickImage, frame: frame)
            StarPreviewLayer(store: store, frame: frame)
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
    private var loadedPictures: Int {
        var found = 0
        for element in store.elements {
            if let id = element.customData?["orionLibraryItemId"]?.stringValue, images.image(for: id) != nil { found += 1 }
            if let screenID = BoardFactory.screenID(fromLink: element.link), screenImage(screenID) != nil { found += 1 }
        }
        return found
    }

    /// The screen's frame in view points, so the page moves and scales with the camera.
    private func liveBox(for session: LiveScreenSession) -> CGRect? {
        guard let element = store.document.element(id: session.elementID), !element.isDeleted else { return nil }
        let box = store.camera.toView(BoardGeometry.box(of: element))
        guard box.width >= 1, box.height >= 1 else { return nil }
        return box
    }

    private var renderer: BoardRenderer {
        BoardRenderer(
            camera: store.camera, dark: scheme == .dark, screenImage: screenImage, libraryImage: images.image(for:),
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
