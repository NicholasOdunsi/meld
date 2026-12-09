import AppKit
import Observation
import OrionAppCore

/// Sleeping pictures for board-only screens. Each `id:rev` is rendered once and kept in memory.
@MainActor
@Observable
final class BoardScreenPictures {
    private var cache: [String: NSImage] = [:]
    @ObservationIgnored private var started: Set<String> = []

    func image(for screen: BoardScreen) -> NSImage? {
        image(for: screen, renderedAt: CGSize(width: 1280, height: 800))
    }

    /// `renderedAt` is the frame's size on the board, so the picture matches the frame it sleeps in.
    func image(for screen: BoardScreen, renderedAt size: CGSize) -> NSImage? {
        let key = "\(screen.id):\(screen.rev)"
        if let image = cache[key] { return image }
        guard !started.contains(key) else { return nil }
        started.insert(key)
        let fitted = CGSize(width: max(size.width, 1), height: max(size.height, 1))
        let growsTo: CGFloat? = fitted.width > 1000 ? 1600 : nil
        Task { [weak self] in
            guard let self else { return }
            var image = await ScreenSnapshotter.render(html: screen.html, size: fitted, growsTo: growsTo)
            if image == nil {
                image = await ScreenSnapshotter.render(html: screen.html, size: fitted, growsTo: growsTo)
            }
            if let image { self.cache[key] = image }
        }
        return nil
    }
}
