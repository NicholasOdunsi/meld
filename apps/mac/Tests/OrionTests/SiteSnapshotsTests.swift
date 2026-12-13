import AppKit
import Foundation
import Testing
@testable import Orion

@MainActor
struct SiteSnapshotsTests {
    private func base() throws -> URL { try #require(URL(string: "http://127.0.0.1:3000/")) }

    @Test func rendersOncePerStarAndPathAtTheFixedSize() async throws {
        var calls: [(URL, CGSize)] = []
        let snapshots = SiteSnapshots { url, size in
            calls.append((url, size))
            return NSImage(size: size)
        }
        let first = await snapshots.load(starID: "STAR", base: try base(), path: "/products/kettle")
        let again = await snapshots.load(starID: "star", base: try base(), path: "/products/kettle")
        #expect(first != nil)
        #expect(again === first)
        #expect(calls.count == 1)
        #expect(calls.first?.0.absoluteString == "http://127.0.0.1:3000/products/kettle")
        #expect(calls.first?.1 == CGSize(width: 1280, height: 800))
        #expect(snapshots.image(starID: "star", path: "/products/kettle") === first)
        #expect(snapshots.image(starID: "star", path: "/cart") == nil)
    }

    @Test func rendersOneAtATimeAndSharesAnInFlightRender() async throws {
        var active = 0
        var peak = 0
        var calls = 0
        let snapshots = SiteSnapshots { _, size in
            calls += 1
            active += 1
            peak = max(peak, active)
            try? await Task.sleep(for: .milliseconds(30))
            active -= 1
            return NSImage(size: size)
        }
        let url = try base()
        async let a = snapshots.load(starID: "s", base: url, path: "/a")
        async let b = snapshots.load(starID: "s", base: url, path: "/b")
        async let c = snapshots.load(starID: "s", base: url, path: "/a")
        let results = await [a, b, c]
        #expect(results.allSatisfy { $0 != nil })
        #expect(peak == 1)
        #expect(calls == 2)
    }

    @Test func aFailedPictureIsNotRetriedUntilForgotten() async throws {
        var calls = 0
        let snapshots = SiteSnapshots { _, _ in
            calls += 1
            return nil
        }
        #expect(await snapshots.load(starID: "s", base: try base(), path: "/") == nil)
        #expect(await snapshots.load(starID: "s", base: try base(), path: "/") == nil)
        #expect(calls == 1)
        snapshots.forget(starID: "S")
        _ = await snapshots.load(starID: "s", base: try base(), path: "/")
        #expect(calls == 2)
    }

    @Test func forgetDropsOnlyThatStar() async throws {
        let snapshots = SiteSnapshots { _, size in NSImage(size: size) }
        _ = await snapshots.load(starID: "one", base: try base(), path: "/")
        _ = await snapshots.load(starID: "two", base: try base(), path: "/")
        snapshots.forget(starID: "one")
        #expect(snapshots.image(starID: "one", path: "/") == nil)
        #expect(snapshots.image(starID: "two", path: "/") != nil)
    }

    @Test func renderSiteTakesAPictureOfARealPage() async throws {
        let html = #"<html><body style="margin:0;background:#f97316"></body></html>"#
        let url = try #require(URL(string: "data:text/html;base64," + Data(html.utf8).base64EncodedString()))
        let image = try #require(await ScreenSnapshotter.renderSite(url: url, size: CGSize(width: 320, height: 200),
                                                                    settle: .milliseconds(50)))
        #expect(image.size.width > 0)
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let colour = try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        #expect(colour.redComponent > 0.8 && colour.blueComponent < 0.4) // orange, not blank
    }
}
