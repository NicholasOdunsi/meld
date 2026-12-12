import AppKit
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

/// Real web views: what a pasted screen's picture looks like, and how the board draws it at 25%.
@MainActor
struct SleepingScreenRenderTests {
    /// A pasted-style page: a stylesheet and a script. Only the script paints the background navy,
    /// so a picture of it that ran no code would be plain white.
    private static let pasted = """
    <!doctype html><html><head><style>html,body{margin:0;height:100%} h1{color:white;font:600 64px system-ui}</style></head>
    <body><h1>Pasted</h1><script>
      document.body.style.background = 'rgb(15,23,42)';
      window.parent.postMessage({ source: 'orion-frame', type: 'ready' }, '*');
    </script></body></html>
    """

    private func rgb(_ image: NSImage, _ fx: Double, _ fy: Double) throws -> (Int, Int, Int) {
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let colour = try #require(rep.colorAt(x: Int(Double(rep.pixelsWide) * fx), y: Int(Double(rep.pixelsHigh) * fy))?.usingColorSpace(.sRGB))
        return (Int(colour.redComponent * 255), Int(colour.greenComponent * 255), Int(colour.blueComponent * 255))
    }

    private func isNavy(_ pixel: (Int, Int, Int)) -> Bool {
        abs(pixel.0 - 15) < 14 && abs(pixel.1 - 23) < 14 && abs(pixel.2 - 42) < 14
    }

    @Test func aLiveRenderRunsThePageSoAPastedScreenIsNotBlank() async throws {
        let live = try #require(await ScreenSnapshotter.renderLive(document: Self.pasted, size: CGSize(width: 390, height: 844)))
        #expect(isNavy(try rgb(live, 0.9, 0.9)))
        // The same page drawn with scripts off, as sleeping pictures were before, is white.
        let staticOnly = try #require(await ScreenSnapshotter.render(html: Self.pasted, size: CGSize(width: 390, height: 844)))
        #expect(!isNavy(try rgb(staticOnly, 0.9, 0.9)))
    }

    @Test func aBoardAt25PercentDrawsThePictureNotAnEmptyBox() async throws {
        let pictures = BoardScreenPictures(disk: nil, retryDelay: .milliseconds(1))
        let size = CGSize(width: 1280, height: 832)
        let start = pictures.version
        let source = SleepingSource.live { size in await ScreenSnapshotter.renderLive(document: Self.pasted, size: size) }
        _ = pictures.screen(frame: "ds-pasted", roomID: "room", revision: "v1", size: size, source: source)
        for _ in 0..<600 where pictures.version == start { try? await Task.sleep(for: .milliseconds(20)) }
        let done = pictures.screen(frame: "ds-pasted", roomID: "room", revision: "v1", size: size, source: source)
        #expect(done.phase == .ready)

        let ids = BoardIDs.counting(now: 1)
        let drawn = BoardFactory.screenFrame(screenID: "ds-pasted", rect: CGRect(origin: .zero, size: size), ids: ids)
        let waiting = BoardFactory.screenFrame(screenID: "ds-waiting", rect: CGRect(x: 1400, y: 0, width: 1280, height: 832), ids: ids)
        let renderer = BoardRenderer(
            camera: BoardCamera(scrollX: 60, scrollY: 60, zoom: 0.25), dark: true,
            screenPicture: { id, _ in id == "ds-pasted" ? done : SleepingScreen(image: nil, phase: .rendering) },
            libraryImage: { _ in nil }, textColor: .white, gridColor: .gray, selectionColor: .blue)
        let board = Canvas(rendersAsynchronously: false) { context, canvasSize in
            renderer.draw([drawn, waiting], selection: [], marquee: nil, editingTextID: nil, in: &context, size: canvasSize)
        }
        .frame(width: 960, height: 320)
        .background(Color.white)
        let imageRenderer = ImageRenderer(content: board)
        imageRenderer.scale = 2
        let image = try #require(imageRenderer.nsImage)

        // Frame 1 sits at view x 15…335, y 15…223; frame 2 at x 365…685.
        #expect(isNavy(try rgb(image, 300.0 / 960, 200.0 / 320)), "the pasted screen shows its picture")
        #expect(!isNavy(try rgb(image, 650.0 / 960, 200.0 / 320)), "a screen still being drawn shows the quiet box")

        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".context")
        // A picture to look at, kept in the workspace's scratch folder. Best effort.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: folder.appendingPathComponent("sleeping-screen-25pct.png"))
        }
    }

    @Test func aTinyZoomStillDrawsThePicture() async throws {
        let picture = NSImage(size: CGSize(width: 1280, height: 832), flipped: false) { rect in
            NSColor(srgbRed: 15 / 255, green: 23 / 255, blue: 42 / 255, alpha: 1).setFill()
            rect.fill()
            return true
        }
        let ids = BoardIDs.counting(now: 1)
        let element = BoardFactory.screenFrame(screenID: "ds-a", rect: CGRect(x: 0, y: 0, width: 1280, height: 832), ids: ids)
        for zoom in [0.1, 0.05, 0.02] {
            let renderer = BoardRenderer(
                camera: BoardCamera(scrollX: 20 / zoom, scrollY: 20 / zoom, zoom: zoom), dark: true,
                screenPicture: { _, _ in SleepingScreen(image: picture, phase: .ready) },
                libraryImage: { _ in nil }, textColor: .white, gridColor: .gray, selectionColor: .blue)
            let board = Canvas(rendersAsynchronously: false) { context, size in
                renderer.draw([element], selection: [], marquee: nil, editingTextID: nil, in: &context, size: size)
            }
            .frame(width: 200, height: 160)
            .background(Color.white)
            let imageRenderer = ImageRenderer(content: board)
            imageRenderer.scale = 2
            let image = try #require(imageRenderer.nsImage)
            // The frame's middle, in view points.
            let middle = CGPoint(x: 20 + 640 * zoom, y: 20 + 416 * zoom)
            #expect(isNavy(try rgb(image, middle.x / 200, middle.y / 160)), "zoom \(zoom)")
        }
    }
}
