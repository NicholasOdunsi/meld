import CoreGraphics
import OrionAppCore
import Testing

struct BoardItemSyncTests {
    private let screen = "3f2a6c1e-0b6d-4c47-9d7e-2c1f0a9b8e71"
    private let flow = "7d1e2f3a-4b5c-4d6e-8f70-1a2b3c4d5e6f"
    private let rect = CGRect(x: 0, y: 0, width: 10, height: 10)
    private var none: BoardDesignItems { BoardDesignItems() }
    private var shown: BoardDesignItems { BoardDesignItems(screenIDs: [screen]) }

    @Test func readsDesignScreensAndFlowsOffTheBoard() {
        let ids = BoardIDs.counting(now: 1)
        let items = BoardDesignItems(elements: [
            BoardFactory.screenFrame(screenID: "ds-" + screen, rect: rect, ids: ids),
            BoardFactory.screenFrame(screenID: "pasted-1", rect: rect, ids: ids),
            BoardFactory.flowCard(flowID: flow, rect: rect, ids: ids),
        ])
        #expect(items == BoardDesignItems(screenIDs: [screen], flowIDs: [flow]))
    }

    @Test func aDeleteWaitsForASavedBoardWithoutTheFrame() {
        var sync = BoardItemSync()
        sync.explicitlyDeleted(shown, board: none)
        #expect(sync.next(board: none, saved: shown) == nil)
        #expect(sync.next(board: none, saved: none) == BoardItemBatch(screenIDs: [screen], deleted: true))
    }

    @Test func aScreenStillOnTheBoardIsNotDeleted() {
        var sync = BoardItemSync()
        sync.explicitlyDeleted(shown, board: shown)
        #expect(!sync.isDismissed(screenID: screen))
        #expect(sync.next(board: shown, saved: none) == nil)
    }

    @Test func aTriedDeleteIsAlwaysUndoneWhenTheFrameComesBack() {
        var sync = BoardItemSync()
        sync.explicitlyDeleted(shown, board: none)
        let delete = sync.next(board: none, saved: none)!
        sync.sending(delete)
        sync.finished(delete, ok: false) // the answer was lost
        sync.onBoard(shown)
        #expect(sync.next(board: shown, saved: none) == BoardItemBatch(screenIDs: [screen], deleted: false))
        let restore = sync.next(board: shown, saved: none)!
        sync.sending(restore)
        sync.finished(restore, ok: true)
        #expect(sync.next(board: shown, saved: shown) == nil)
        #expect(sync.attempted.isEmpty)
    }

    @Test func theServersBoardClearsDeletesItStillShows() {
        var sync = BoardItemSync()
        sync.explicitlyDeleted(shown, board: none)
        sync.onBoard(shown)
        #expect(!sync.isDismissed(screenID: screen))
        #expect(sync.next(board: shown, saved: shown) == nil)
    }

    @Test func aConfirmedDeleteIsNotSentTwice() {
        var sync = BoardItemSync()
        sync.explicitlyDeleted(shown, board: none)
        let delete = sync.next(board: none, saved: none)!
        sync.sending(delete)
        sync.finished(delete, ok: true)
        #expect(sync.next(board: none, saved: none) == nil)
        #expect(sync.isDismissed(screenID: screen))
    }
}
