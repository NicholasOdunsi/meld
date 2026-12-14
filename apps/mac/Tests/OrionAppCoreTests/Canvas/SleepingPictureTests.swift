import CoreGraphics
import Testing
@testable import OrionAppCore

struct SleepingFramePlanTests {
    @Test func aPictureIsDrawnAtEveryZoomEvenTinyOnes() {
        for width in [1, 8, 40, 320, 1280, 6000] as [CGFloat] {
            #expect(SleepingFramePlan.look(phase: .ready, onScreenWidth: width) == .picture)
            #expect(SleepingFramePlan.look(phase: .refreshing, onScreenWidth: width) == .picture)
        }
    }

    @Test func aPlaceholderCarriesNoCaptionWhenTooSmallToRead() {
        #expect(SleepingFramePlan.look(phase: .rendering, onScreenWidth: 60) == .placeholder(caption: nil))
        #expect(SleepingFramePlan.look(phase: .unavailable, onScreenWidth: 60) == .placeholder(caption: nil))
    }

    @Test func aBigPlaceholderSaysWhatIsHappening() {
        #expect(SleepingFramePlan.look(phase: .rendering, onScreenWidth: 400) == .placeholder(caption: "Making a picture…"))
        #expect(SleepingFramePlan.look(phase: .unavailable, onScreenWidth: 400) == .placeholder(caption: "Double-click to use it"))
    }

    @Test func theCaptionAppearsExactlyAtTheThreshold() {
        let edge = SleepingFramePlan.captionMinWidth
        #expect(SleepingFramePlan.look(phase: .rendering, onScreenWidth: edge - 1) == .placeholder(caption: nil))
        #expect(SleepingFramePlan.look(phase: .rendering, onScreenWidth: edge) != .placeholder(caption: nil))
    }
}

struct SleepingPictureBookTests {
    private let desktop = CGSize(width: 1280, height: 832)

    @Test func aNewFrameAsksForOneRenderAndShowsAPlaceholderMeanwhile() {
        var book = SleepingPictureBook<String>()
        let first = book.lookup(frame: "a", revision: "v1", size: desktop)
        #expect(first.picture == nil)
        #expect(first.phase == .rendering)
        #expect(first.ticket != nil)
        // Every redraw while it renders asks again. Only the first starts work.
        let second = book.lookup(frame: "a", revision: "v1", size: desktop)
        #expect(second.phase == .rendering)
        #expect(second.ticket == nil)
    }

    @Test func aFinishedRenderIsReadyAndNeverRenderedAgain() throws {
        var book = SleepingPictureBook<String>()
        let ticket = try #require(book.lookup(frame: "a", revision: "v1", size: desktop).ticket)
        let changed = book.finish(frame: "a", ticket: ticket, revision: "v1", size: desktop, picture: "pic1")
        #expect(changed)
        let after = book.lookup(frame: "a", revision: "v1", size: desktop)
        #expect(after.picture == "pic1")
        #expect(after.phase == .ready)
        #expect(after.ticket == nil)
    }

    @Test func aNewRevisionKeepsTheOldPictureUntilTheNewOneArrives() throws {
        var book = SleepingPictureBook<String>()
        let first = try #require(book.lookup(frame: "a", revision: "v1", size: desktop).ticket)
        book.finish(frame: "a", ticket: first, revision: "v1", size: desktop, picture: "old")
        let edited = book.lookup(frame: "a", revision: "v2", size: desktop)
        #expect(edited.picture == "old")
        #expect(edited.phase == .refreshing)
        let ticket = try #require(edited.ticket)
        book.finish(frame: "a", ticket: ticket, revision: "v2", size: desktop, picture: "new")
        let done = book.lookup(frame: "a", revision: "v2", size: desktop)
        #expect(done.picture == "new")
        #expect(done.phase == .ready)
    }

    @Test func aResizedFrameIsRenderedAgainButASmallNudgeIsNot() throws {
        var book = SleepingPictureBook<String>()
        let first = try #require(book.lookup(frame: "a", revision: "v1", size: desktop).ticket)
        book.finish(frame: "a", ticket: first, revision: "v1", size: desktop, picture: "wide")
        let nudged = book.lookup(frame: "a", revision: "v1", size: CGSize(width: 1281, height: 833))
        #expect(nudged.phase == .ready)
        let narrow = book.lookup(frame: "a", revision: "v1", size: CGSize(width: 600, height: 832))
        #expect(narrow.phase == .refreshing)
        #expect(narrow.picture == "wide")
        #expect(narrow.ticket != nil)
    }

    @Test func aPictureTakenFromTheAwakeScreenBeatsARenderStartedBeforeIt() throws {
        var book = SleepingPictureBook<String>()
        let ticket = try #require(book.lookup(frame: "a", revision: "v1", size: desktop).ticket)
        book.adopt(frame: "a", revision: "v1", size: desktop, picture: "awake")
        // The older render lands late. The awake picture stays.
        let replaced = book.finish(frame: "a", ticket: ticket, revision: "v1", size: desktop, picture: "stale")
        #expect(replaced == false)
        let after = book.lookup(frame: "a", revision: "v1", size: desktop)
        #expect(after.picture == "awake")
    }

    @Test func anAwakePictureStaysVisibleWhileTheSavedVersionIsRendered() throws {
        var book = SleepingPictureBook<String>()
        book.adopt(frame: "a", revision: "v1", size: desktop, picture: "edited while awake")
        // The edit is saved as v2. The picture of the edit shows until v2 has its own.
        let lookup = book.lookup(frame: "a", revision: "v2", size: desktop)
        #expect(lookup.picture == "edited while awake")
        #expect(lookup.phase == .refreshing)
        #expect(lookup.ticket != nil)
    }

    @Test func aPictureMadeBeforeTheVersionWasKnownTakesTheFirstVersionThatShowsUp() {
        var book = SleepingPictureBook<String>()
        book.adopt(frame: "a", revision: nil, size: desktop, picture: "pasted")
        let unknown = book.lookup(frame: "a", revision: "", size: desktop)
        #expect(unknown.phase == .ready)
        let known = book.lookup(frame: "a", revision: "v1", size: desktop)
        #expect(known.picture == "pasted")
        #expect(known.phase == .ready)
        #expect(known.ticket == nil)
        // Only the first one. The next version is a real change.
        let edited = book.lookup(frame: "a", revision: "v2", size: desktop)
        #expect(edited.phase == .refreshing)
    }

    @Test func aFailedRenderIsTriedAgainThenGivenUpOn() throws {
        var book = SleepingPictureBook<String>()
        for attempt in 1...SleepingPictureBook<String>.maxFailures {
            let lookup = book.lookup(frame: "a", revision: "v1", size: desktop)
            #expect(lookup.phase == .rendering)
            let ticket = try #require(lookup.ticket, "attempt \(attempt) should still be allowed")
            book.finish(frame: "a", ticket: ticket, revision: "v1", size: desktop, picture: nil)
        }
        let gaveUp = book.lookup(frame: "a", revision: "v1", size: desktop)
        #expect(gaveUp.phase == .unavailable)
        #expect(gaveUp.ticket == nil)
        // An edit is a fresh start.
        let edited = book.lookup(frame: "a", revision: "v2", size: desktop)
        #expect(edited.phase == .rendering)
        #expect(edited.ticket != nil)
    }

    @Test func nothingIsRenderedWhileTheScreenCannotBeRenderedYet() throws {
        var book = SleepingPictureBook<String>()
        let building = book.lookup(frame: "a", revision: "v1", size: desktop, canRender: false)
        #expect(building.phase == .rendering)
        #expect(building.ticket == nil)
        // Once it can, the very first lookup starts the render.
        let built = book.lookup(frame: "a", revision: "v1", size: desktop)
        #expect(built.ticket != nil)
    }

    @Test func framesAreIndependentAndRemovable() throws {
        var book = SleepingPictureBook<String>()
        book.adopt(frame: "a", revision: "v1", size: desktop, picture: "A")
        book.adopt(frame: "b", revision: "v1", size: desktop, picture: "B")
        book.remove(frame: "a")
        let gone = book.lookup(frame: "a", revision: "v1", size: desktop, canRender: false)
        let kept = book.lookup(frame: "b", revision: "v1", size: desktop)
        #expect(gone.picture == nil)
        #expect(kept.picture == "B")
    }
}

struct LiveWakeStageTests {
    private func stage(
        opening: Bool = false, failed: Bool = false, stuck: Bool = false, hasDocument: Bool = true, painted: Bool = false
    ) -> LiveWakeStage {
        LiveWakeStage.stage(opening: opening, failed: failed, stuck: stuck, hasDocument: hasDocument, painted: painted)
    }

    @Test func thePictureStaysWhileTheEngineGetsTheScreenReady() {
        let wake = stage(opening: true, hasDocument: false)
        #expect(wake == .opening)
        #expect(wake.showsLivePage == false)
        #expect(wake.showsOpeningHint)
    }

    @Test func aLoadedPageStaysOutOfSightUntilItHasPainted() {
        let wake = stage()
        #expect(wake == .loading)
        #expect(wake.showsLivePage == false)
        #expect(wake.showsOpeningHint)
    }

    @Test func thePageTakesOverOnlyOncePainted() {
        let wake = stage(painted: true)
        #expect(wake == .live)
        #expect(wake.showsLivePage)
        #expect(wake.showsOpeningHint == false)
    }

    @Test func anEditThatReloadsAPaintedPageDoesNotCoverItAgain() {
        #expect(stage(opening: false, painted: true) == .live)
    }

    @Test func aReloadAfterBeingStuckCoversThePageAgain() {
        // `reload()` empties the document and forgets the paint.
        #expect(stage(opening: true, hasDocument: false, painted: false) == .opening)
    }

    @Test func aScreenThatCouldNotOpenKeepsItsPictureAndShowsTheError() {
        let wake = stage(failed: true)
        #expect(wake == .failed)
        #expect(wake.showsLivePage == false)
        #expect(wake.showsOpeningHint == false)
    }

    @Test func aScreenThatPaintedThenErroredKeepsShowingThePage() {
        #expect(stage(failed: true, painted: true) == .live)
    }

    @Test func aStuckPageStaysUpSoTheStoppedCardCanSitOverIt() {
        #expect(stage(stuck: true).showsLivePage)
    }
}
