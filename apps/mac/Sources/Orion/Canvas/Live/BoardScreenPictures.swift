import AppKit
import Observation
import OrionAppCore

/// What a sleeping frame has to draw: a picture when there is one, and how far along it is.
struct SleepingScreen {
    var image: NSImage?
    var phase: SleepingPicturePhase

    static let unavailable = SleepingScreen(image: nil, phase: .unavailable)
}

/// Where a frame's picture comes from.
enum SleepingSource {
    /// A static page (a board-only screen), drawn with scripts off.
    case html(String)
    /// A screen only the live engine can compile (React, or pasted code). Called after the
    /// frame has been asleep and without a picture for a moment.
    case live(@MainActor (_ size: CGSize) async -> NSImage?)
}

/// Sleeping pictures for the screens on a board. Each frame's picture belongs to a version and a
/// size; when either changes the old picture stays up while a new one is made, so a frame is never
/// blank. Pictures also come from the live screen itself (when it was awake), and are kept on disk.
@MainActor
@Observable
final class BoardScreenPictures {
    typealias StaticRenderer = @MainActor (_ html: String, _ size: CGSize) async -> NSImage?

    /// Bumps whenever a picture changes, so a board that read it redraws.
    private(set) var version = 0

    @ObservationIgnored private var book = SleepingPictureBook<NSImage>()
    @ObservationIgnored private let disk: SleepingPictureDisk?
    @ObservationIgnored private let renderStatic: StaticRenderer
    @ObservationIgnored private let staticGate = RenderGate(limit: 2)
    @ObservationIgnored private let liveGate = RenderGate(limit: 1)
    @ObservationIgnored private let retryDelay: Duration

    init(
        disk: SleepingPictureDisk? = .standard,
        retryDelay: Duration = .seconds(2),
        renderStatic: @escaping StaticRenderer = BoardScreenPictures.snapshot
    ) {
        self.disk = disk
        self.retryDelay = retryDelay
        self.renderStatic = renderStatic
    }

    /// The frame's picture. `revision` is nil while the screen's version isn't known yet. With no
    /// `source` nothing is rendered (the screen is still being built); a picture already held is
    /// still returned.
    func screen(
        frame: String, roomID: String, revision: String?, size: CGSize, source: SleepingSource?
    ) -> SleepingScreen {
        let key = revision ?? ""
        let size = Self.fitted(size)
        let first = book.lookup(frame: frame, revision: key, size: size, canRender: false)
        if first.phase == .ready { return SleepingScreen(image: first.picture, phase: .ready) }
        if let revision, let image = disk?.image(room: roomID, frame: frame, revision: revision, size: size) {
            book.adopt(frame: frame, revision: revision, size: size, picture: image)
            version += 1
            return SleepingScreen(image: image, phase: .ready)
        }
        guard let source else { return SleepingScreen(image: first.picture, phase: first.phase) }
        let lookup = book.lookup(frame: frame, revision: key, size: size)
        if let ticket = lookup.ticket {
            start(ticket: ticket, frame: frame, roomID: roomID, revision: revision, size: size, source: source)
        }
        return SleepingScreen(image: lookup.picture, phase: lookup.phase)
    }

    /// Drops the picture held for a frame, so the next draw asks for the version Canvas has now.
    func forget(frame: String) {
        book.remove(frame: frame)
        version += 1
    }

    /// The page as it was when the screen was last awake. `html` is the page's own scriptless copy.
    func adopt(html: String, frame: String, roomID: String, revision: String?, size: CGSize) async {
        let size = Self.fitted(size)
        let image = await staticGate.run { await self.renderStatic(html, size) }
        guard let image else { return }
        book.adopt(frame: frame, revision: revision, size: size, picture: image)
        if let revision { disk?.save(image, room: roomID, frame: frame, revision: revision, size: size) }
        version += 1
    }

    private func start(
        ticket: Int, frame: String, roomID: String, revision: String?, size: CGSize, source: SleepingSource
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let image = await render(source, size: size)
            if image == nil { try? await Task.sleep(for: retryDelay) }
            let changed = book.finish(frame: frame, ticket: ticket, revision: revision ?? "", size: size, picture: image)
            if let image, let revision { disk?.save(image, room: roomID, frame: frame, revision: revision, size: size) }
            if changed || image == nil { version += 1 }
        }
    }

    private func render(_ source: SleepingSource, size: CGSize) async -> NSImage? {
        switch source {
        case .html(let html):
            return await staticGate.run { await self.renderStatic(html, size) }
        case .live(let make):
            return await liveGate.run { await make(size) }
        }
    }

    /// The size a picture is made at: the frame's size on the board, never smaller than a point.
    private static func fitted(_ size: CGSize) -> CGSize {
        CGSize(width: max(size.width.rounded(), 1), height: max(size.height.rounded(), 1))
    }

    /// A static page drawn with scripts off, tried twice. A tall desktop page is kept whole, up to 1600.
    static func snapshot(html: String, size: CGSize) async -> NSImage? {
        let growsTo: CGFloat? = size.width > 1000 ? 1600 : nil
        if let image = await ScreenSnapshotter.render(html: html, size: size, growsTo: growsTo) { return image }
        return await ScreenSnapshotter.render(html: html, size: size, growsTo: growsTo)
    }
}

/// Lets only a few pictures be made at once. A board with many screens would otherwise open many web views.
@MainActor
final class RenderGate {
    private let limit: Int
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func run<T>(_ work: @MainActor () async -> T) async -> T {
        if running < limit {
            running += 1
        } else {
            await withCheckedContinuation { waiters.append($0) }
        }
        let result = await work()
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
        return result
    }
}

/// Pictures kept between launches, so a screen that can only be drawn by the live engine isn't
/// re-rendered every time the app opens. One PNG per room, frame, version and size.
struct SleepingPictureDisk: Sendable {
    let directory: URL

    static let standard: SleepingPictureDisk = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let disk = SleepingPictureDisk(
            directory: caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Orion")
                .appendingPathComponent("SleepingPictures-v1"))
        disk.prune(olderThan: 30 * 24 * 60 * 60)
        return disk
    }()

    @MainActor
    func image(room: String, frame: String, revision: String, size: CGSize) -> NSImage? {
        NSImage(contentsOf: file(room: room, frame: frame, revision: revision, size: size))
    }

    @MainActor
    func save(_ image: NSImage, room: String, frame: String, revision: String, size: CGSize) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? png.write(to: file(room: room, frame: frame, revision: revision, size: size))
    }

    func file(room: String, frame: String, revision: String, size: CGSize) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        func clean(_ text: String) -> String {
            String(String.UnicodeScalarView(text.unicodeScalars.map { allowed.contains($0) ? $0 : "_" }))
        }
        let name = [room, frame, revision].map(clean).joined(separator: "~") + "~\(Int(size.width))x\(Int(size.height)).png"
        return directory.appendingPathComponent(name)
    }

    /// Drops pictures nobody has asked for in a while.
    func prune(olderThan age: TimeInterval) {
        let cutoff = Date().addingTimeInterval(-age)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff { try? FileManager.default.removeItem(at: file) }
        }
    }
}
