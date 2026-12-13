import AppKit
import Foundation
import Observation

/// Pictures of a running site's pages for flow cards that aren't live, cached per Star + path.
/// One page renders at a time so a map with many cards doesn't load many sites at once.
@MainActor
@Observable
final class SiteSnapshots {
    typealias Render = @MainActor (URL, CGSize) async -> NSImage?

    static let shared = SiteSnapshots()
    /// Every picture is taken at this size (spec 3b).
    static let pageSize = CGSize(width: 1280, height: 800)

    private(set) var images: [String: NSImage] = [:]
    @ObservationIgnored private var failed: Set<String> = []
    @ObservationIgnored private var inFlight: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private let render: Render

    init(render: @escaping Render = { url, size in await ScreenSnapshotter.renderSite(url: url, size: size) }) {
        self.render = render
    }

    static func key(starID: String, path: String) -> String { starID.lowercased() + "\u{1f}" + path }

    func image(starID: String, path: String) -> NSImage? {
        images[Self.key(starID: starID, path: path)]
    }

    /// The cached picture, or a new one from `base + path`. A failure is remembered until `forget`.
    @discardableResult
    func load(starID: String, base: URL, path: String) async -> NSImage? {
        let key = Self.key(starID: starID, path: path)
        if let image = images[key] { return image }
        if failed.contains(key) { return nil }
        if let running = inFlight[key] {
            await running.value
            return images[key]
        }
        guard let url = PageRoute.url(base: base, route: path) else { return nil }
        let previous = last
        let render = render
        let task = Task { @MainActor [weak self] in
            await previous?.value
            let image = await render(url, Self.pageSize)
            guard let self else { return }
            if let image { self.images[key] = image } else { self.failed.insert(key) }
            self.inFlight[key] = nil
        }
        inFlight[key] = task
        last = task
        await task.value
        return images[key]
    }

    /// Drops a Star's pictures (after Refresh map, or when its code changed).
    func forget(starID: String) {
        let prefix = starID.lowercased() + "\u{1f}"
        images = images.filter { !$0.key.hasPrefix(prefix) }
        failed = failed.filter { !$0.hasPrefix(prefix) }
    }
}
