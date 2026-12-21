import CoreGraphics
import OrionAppCore
import Testing

struct BoardItemChangesTests {
    private let screen = "3f2a6c1e-0b6d-4c47-9d7e-2c1f0a9b8e71"
    private let flow = "7d1e2f3a-4b5c-4d6e-8f70-1a2b3c4d5e6f"
    private let rect = CGRect(x: 0, y: 0, width: 10, height: 10)

    @Test func readsDesignScreensAndFlowsOffTheBoard() {
        let ids = BoardIDs.counting(now: 1)
        let items = BoardDesignItems(elements: [
            BoardFactory.screenFrame(screenID: "ds-" + screen, rect: rect, ids: ids),
            BoardFactory.screenFrame(screenID: "pasted-1", rect: rect, ids: ids),
            BoardFactory.flowCard(flowID: flow, rect: rect, ids: ids),
        ])
        #expect(items == BoardDesignItems(screenIDs: [screen], flowIDs: [flow]))
    }

    @Test func aRemovalIsSentOnceAndRemembered() {
        var changes = BoardItemChanges()
        changes.record(from: BoardDesignItems(screenIDs: [screen], flowIDs: [flow]), to: BoardDesignItems())
        #expect(changes.isDismissed(screenID: screen) && changes.isDismissed(flowID: flow))
        #expect(changes.take() == [BoardItemBatch(screenIDs: [screen], flowIDs: [flow], deleted: true)])
        #expect(!changes.hasPending)
        #expect(changes.isDismissed(screenID: screen))
    }

    @Test func undoBeforeSendingCancelsOut() {
        var changes = BoardItemChanges()
        let on = BoardDesignItems(screenIDs: [screen])
        changes.record(from: on, to: BoardDesignItems())
        changes.record(from: BoardDesignItems(), to: on)
        #expect(!changes.hasPending)
        #expect(!changes.isDismissed(screenID: screen))
    }

    @Test func undoAfterSendingRestores() {
        var changes = BoardItemChanges()
        let on = BoardDesignItems(screenIDs: [screen])
        changes.record(from: on, to: BoardDesignItems())
        _ = changes.take()
        changes.record(from: BoardDesignItems(), to: on)
        #expect(changes.take() == [BoardItemBatch(screenIDs: [screen], flowIDs: [], deleted: false)])
    }

    @Test func placingANewScreenChangesNothing() {
        var changes = BoardItemChanges()
        changes.record(from: BoardDesignItems(), to: BoardDesignItems(screenIDs: [screen]))
        #expect(!changes.hasPending)
    }

    @Test func aFailedRemovalComesBackUnlessUndone() {
        var changes = BoardItemChanges()
        let on = BoardDesignItems(screenIDs: [screen])
        changes.record(from: on, to: BoardDesignItems())
        let batch = changes.take()[0]
        changes.failed(batch)
        #expect(changes.take() == [batch])
        // Undone while the call was out: the server never removed it, so nothing is owed.
        changes.record(from: BoardDesignItems(), to: on)
        changes.failed(batch)
        #expect(!changes.hasPending)
    }
}
