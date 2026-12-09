import AppKit
import Foundation
import ImageIO
import Observation
import OrionAppCore

/// Pictures dropped, pasted, or picked onto the board.
///
/// The local image is cached immediately, uploaded, then added at its pixel size
/// (at most 480 wide) centred on the drop point. A failed upload adds nothing.
@MainActor
@Observable
final class BoardImages {
    private static let maxBytes = 20_000_000
    private static let maxWidth = 480.0
    private static let acceptedTypes: Set<String> = [
        "image/png", "image/jpeg", "image/jpg", "image/gif", "image/webp", "image/heic", "image/heif",
    ]

    /// Library id (lowercased) → picture. Observable so the board redraws when a fetch arrives.
    private var cache: [String: NSImage] = [:]
    /// Ids that already started a fetch, so a redraw doesn't ask again.
    @ObservationIgnored private var fetchesStarted: Set<String> = []
    @ObservationIgnored private let upload: @MainActor (Data, String) async -> UUID?
    @ObservationIgnored private let fetch: @MainActor (UUID) async -> NSImage?

    init(
        upload: @escaping @MainActor (Data, String) async -> UUID?,
        fetch: @escaping @MainActor (UUID) async -> NSImage?
    ) {
        self.upload = upload
        self.fetch = fetch
    }

    /// The cached picture, or nil while the one fetch for this id is still running.
    func image(for libraryItemID: String) -> NSImage? {
        let key = libraryItemID.lowercased()
        if let image = cache[key] { return image }
        guard let id = UUID(uuidString: libraryItemID), !fetchesStarted.contains(key) else { return nil }
        fetchesStarted.insert(key)
        Task { [weak self] in
            guard let self else { return }
            let image = await self.fetch(id)
            if let image { self.cache[key] = image }
        }
        return nil
    }

    /// Shows `data` from memory, uploads it, then adds the picture. False when it isn't added.
    func place(_ data: Data, mimeType: String, at scene: CGPoint, in store: BoardStore) async -> Bool {
        let mime = mimeType.split(separator: ";").first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
        guard data.count <= Self.maxBytes, Self.acceptedTypes.contains(mime),
              let image = NSImage(data: data), image.size.width > 0, image.size.height > 0,
              let pixel = Self.pixelSize(of: image, data: data) else { return false }

        let pending = "pending-\(UUID().uuidString.lowercased())"
        cache[pending] = image
        guard let itemID = await upload(data, mimeType) else {
            cache[pending] = nil
            store.say("Couldn't add that picture. Try again.")
            return false
        }

        let libraryID = itemID.uuidString.lowercased()
        cache[libraryID] = image
        cache[pending] = nil
        let rect = Self.rect(pixelSize: pixel, centeredAt: scene)
        store.edit { $0.append(BoardFactory.image(libraryItemID: itemID, rect: rect, ids: store.ids)) }
        return true
    }

    /// Pixel size of the file. Falls back to the image's point size when the file has none.
    private static func pixelSize(of image: NSImage, data: Data) -> CGSize? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int,
           width > 0, height > 0 {
            return CGSize(width: width, height: height)
        }
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        return size
    }

    /// `pixelSize` scaled so the width is at most 480, centred on `scene`.
    private static func rect(pixelSize: CGSize, centeredAt scene: CGPoint) -> CGRect {
        let width = Double(pixelSize.width)
        let height = Double(pixelSize.height)
        let scale = width > maxWidth ? maxWidth / width : 1
        let fittedWidth = width * scale
        let fittedHeight = height * scale
        return CGRect(
            x: Double(scene.x) - fittedWidth / 2,
            y: Double(scene.y) - fittedHeight / 2,
            width: fittedWidth,
            height: fittedHeight
        )
    }
}
