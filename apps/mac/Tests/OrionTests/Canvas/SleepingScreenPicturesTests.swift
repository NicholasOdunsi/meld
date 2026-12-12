import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct SleepingScreenPicturesTests {
    private let size = CGSize(width: 1280, height: 832)

    /// Counts renders and hands out images whose width says which render made them.
    @MainActor
    final class Renders {
        var calls: [String] = []
        var results: [NSImage?] = []

        func render(_ html: String, _ size: CGSize) async -> NSImage? {
            calls.append(html)
            if !results.isEmpty { return results.removeFirst() }
            return NSImage(size: CGSize(width: Double(calls.count), height: 1))
        }
    }

    private func pictures(_ renders: Renders) -> BoardScreenPictures {
        BoardScreenPictures(disk: nil, retryDelay: .milliseconds(1)) { html, size in await renders.render(html, size) }
    }

    private func changes(of pictures: BoardScreenPictures, after version: Int) async {
        for _ in 0..<400 where pictures.version == version { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func screen(_ pictures: BoardScreenPictures, revision: String? = "r1", html: String = "<p>a</p>") -> SleepingScreen {
        pictures.screen(frame: "board-1", roomID: "room", revision: revision, size: size, source: .html(html))
    }

    @Test func aFrameShowsAPlaceholderThenItsPicture() async {
        let renders = Renders()
        let pictures = pictures(renders)
        let start = pictures.version
        let first = screen(pictures)
        #expect(first.image == nil)
        #expect(first.phase == .rendering)
        await changes(of: pictures, after: start)
        let second = screen(pictures)
        #expect(second.phase == .ready)
        #expect(second.image != nil)
        #expect(renders.calls.count == 1)
    }

    @Test func redrawsWhileRenderingDoNotStartMoreRenders() async {
        let renders = Renders()
        let pictures = pictures(renders)
        let start = pictures.version
        for _ in 0..<20 { _ = screen(pictures) }
        await changes(of: pictures, after: start)
        for _ in 0..<20 { _ = screen(pictures) }
        #expect(renders.calls.count == 1)
    }

    @Test func aNewRevisionKeepsThePictureUpWhileTheNewOneIsMade() async throws {
        let renders = Renders()
        let pictures = pictures(renders)
        var start = pictures.version
        _ = screen(pictures, revision: "r1")
        await changes(of: pictures, after: start)
        let old = try #require(screen(pictures, revision: "r1").image)

        start = pictures.version
        let edited = screen(pictures, revision: "r2", html: "<p>b</p>")
        #expect(edited.phase == .refreshing)
        #expect(edited.image === old)
        await changes(of: pictures, after: start)
        let fresh = screen(pictures, revision: "r2", html: "<p>b</p>")
        #expect(fresh.phase == .ready)
        #expect(fresh.image !== old)
        #expect(renders.calls == ["<p>a</p>", "<p>b</p>"])
    }

    @Test func aFailingRenderGivesUpAfterThreeTriesButStillHasAPlaceholder() async {
        let renders = Renders()
        renders.results = [nil, nil, nil, nil, nil]
        let pictures = pictures(renders)
        for _ in 0..<SleepingPictureBook<NSImage>.maxFailures {
            let start = pictures.version
            let looked = screen(pictures)
            #expect(looked.phase == .rendering)
            await changes(of: pictures, after: start)
        }
        let after = screen(pictures)
        #expect(after.phase == .unavailable)
        #expect(after.image == nil)
        #expect(renders.calls.count == SleepingPictureBook<NSImage>.maxFailures)
    }

    @Test func nothingIsRenderedWithoutASourceButAHeldPictureStillShows() async {
        let renders = Renders()
        let pictures = pictures(renders)
        let waiting = pictures.screen(frame: "ds-1", roomID: "room", revision: "v1", size: size, source: nil)
        #expect(waiting.phase == .rendering)
        #expect(renders.calls.isEmpty)

        await pictures.adopt(html: "<p>awake</p>", frame: "ds-1", roomID: "room", revision: "v1", size: size)
        let held = pictures.screen(frame: "ds-1", roomID: "room", revision: "v1", size: size, source: nil)
        #expect(held.phase == .ready)
        #expect(held.image != nil)
    }

    @Test func aPictureTakenBeforeTheVersionWasKnownCarriesOverToIt() async {
        let renders = Renders()
        let pictures = pictures(renders)
        await pictures.adopt(html: "<p>pasted</p>", frame: "ds-1", roomID: "room", revision: nil, size: size)
        let early = pictures.screen(frame: "ds-1", roomID: "room", revision: nil, size: size, source: nil)
        #expect(early.phase == .ready)
        let known = pictures.screen(frame: "ds-1", roomID: "room", revision: "v1", size: size, source: .html("<p>x</p>"))
        #expect(known.phase == .ready)
        #expect(renders.calls == ["<p>pasted</p>"], "the saved version needs no render of its own")
    }

    @Test func aLiveSourceIsAskedOnceAtTheFramesSize() async {
        let renders = Renders()
        let pictures = pictures(renders)
        var asked: [CGSize] = []
        let start = pictures.version
        let source = SleepingSource.live { size in
            asked.append(size)
            return NSImage(size: CGSize(width: 10, height: 10))
        }
        _ = pictures.screen(frame: "ds-1", roomID: "room", revision: "v1", size: size, source: source)
        _ = pictures.screen(frame: "ds-1", roomID: "room", revision: "v1", size: size, source: source)
        await changes(of: pictures, after: start)
        let done = pictures.screen(frame: "ds-1", roomID: "room", revision: "v1", size: size, source: source)
        #expect(done.phase == .ready)
        #expect(asked == [size])
    }

    @Test func pictureFilesLiveUnderTheRoomFrameVersionAndSize() {
        let disk = SleepingPictureDisk(directory: URL(fileURLWithPath: "/tmp/pictures"))
        let name = disk.file(room: "room/1", frame: "ds-ab", revision: "v 2", size: CGSize(width: 390, height: 844)).lastPathComponent
        #expect(name == "room_1~ds-ab~v_2~390x844.png")
    }
}
