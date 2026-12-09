import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct BoardImagesTests {
    private func pngData() throws -> Data {
        let image = NSImage(size: NSSize(width: 960, height: 480))
        image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 960, height: 480).fill(); image.unlockFocus()
        let rep = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    /// BoardStore holds its source weakly. `source` has to stay in this local for the whole test,
    /// or it is gone before open() and the board never loads.
    private func openStore() async -> (BoardStore, FakeBoardSource) {
        let source = FakeBoardSource()
        let store = BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 0 })
        await store.open()
        return (store, source)
    }

    @Test func placesAnUploadedPictureScaledDown() async throws {
        let (store, source) = await openStore()
        defer { withExtendedLifetime(source) {} }
        let item = UUID()
        let images = BoardImages(upload: { _, _ in item }, fetch: { _ in nil })
        let placed = await images.place(try pngData(), mimeType: "image/png", at: CGPoint(x: 0, y: 0), in: store)
        #expect(placed)
        let element = try #require(store.elements.first)
        #expect(element.kind == .image)
        #expect(element.width == 480 && element.height == 240)
        #expect(element.x == -240 && element.y == -120)
        #expect(element.customData?["orionLibraryItemId"] == .string(item.uuidString.lowercased()))
        #expect(images.image(for: item.uuidString.lowercased()) != nil)
    }

    @Test func failedUploadAddsNothing() async throws {
        let (store, source) = await openStore()
        defer { withExtendedLifetime(source) {} }
        let images = BoardImages(upload: { _, _ in nil }, fetch: { _ in nil })
        #expect(await images.place(try pngData(), mimeType: "image/png", at: .zero, in: store) == false)
        #expect(store.elements.isEmpty)
        #expect(store.notice == "Couldn't add that picture. Try again.")
    }

    @Test func refusesHugeOrNonImageData() async throws {
        let (store, source) = await openStore()
        defer { withExtendedLifetime(source) {} }
        let images = BoardImages(upload: { _, _ in UUID() }, fetch: { _ in nil })
        #expect(await images.place(Data("not an image".utf8), mimeType: "image/png", at: .zero, in: store) == false)
        #expect(store.elements.isEmpty)
    }
}
