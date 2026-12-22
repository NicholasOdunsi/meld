import CoreGraphics
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
final class FakeBoardSource: BoardSource {
    var readResult: BoardReadResult = .ok(revision: 1, document: BoardDocument())
    var saveResults: [BoardSaveResult] = []
    var saves: [(revision: Int, document: BoardDocument)] = []

    func readBoard(roomID: String) async -> BoardReadResult { readResult }

    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult {
        if let decoded = try? BoardDocument.decode(document) { saves.append((expectedRevision, decoded)) }
        return saveResults.isEmpty ? .saved(revision: expectedRevision + 1) : saveResults.removeFirst()
    }

    func setItemsDeleted(roomID: String, screenIDs: [String], flowIDs: [String], deleted: Bool) async -> Bool { true }
}

/// A board on a server: saves are checked against its revision, and can be held on their way.
@MainActor
final class FakeBoardServer: BoardSource {
    var revision: Int
    var document: BoardDocument
    var reads = 0
    /// Saves wait until `releaseSave()`, like a slow network.
    var holdSaves = false
    /// The next save is written but its answer is lost.
    var loseNextReply = false
    var itemCalls: [BoardItemBatch] = []
    var acceptItems = true
    /// Item requests are applied but their answer is lost.
    var loseItemReplies = false
    private(set) var deletedOnServer = BoardDesignItems()
    private var held: CheckedContinuation<Void, Never>?

    init(revision: Int, document: BoardDocument) {
        self.revision = revision
        self.document = document
    }

    func readBoard(roomID: String) async -> BoardReadResult {
        reads += 1
        return .ok(revision: revision, document: document)
    }

    func saveBoard(roomID: String, expectedRevision: Int, document data: Data) async -> BoardSaveResult {
        if holdSaves { await withCheckedContinuation { held = $0 } }
        guard expectedRevision == revision, let decoded = try? BoardDocument.decode(data) else {
            return .conflict(revision: revision)
        }
        revision += 1
        document = decoded
        if loseNextReply {
            loseNextReply = false
            return .failed
        }
        return .saved(revision: revision)
    }

    func setItemsDeleted(roomID: String, screenIDs: [String], flowIDs: [String], deleted: Bool) async -> Bool {
        let batch = BoardItemBatch(screenIDs: Set(screenIDs), flowIDs: Set(flowIDs), deleted: deleted)
        itemCalls.append(batch)
        guard acceptItems else { return false }
        deletedOnServer = deleted ? deletedOnServer.union(batch.items) : deletedOnServer.subtracting(batch.items)
        return !loseItemReplies
    }

    func waitForHeldSave() async {
        while held == nil { await Task.yield() }
    }

    func releaseSave() {
        holdSaves = false
        held?.resume()
        held = nil
    }
}

@MainActor
struct BoardStoreTests {
    private func rect(_ id: String) -> BoardElement {
        BoardElement(id: id, type: "rectangle", fields: ["x": .int(0), "y": .int(0), "width": .int(10), "height": .int(10)])
    }

    private func store(_ source: some BoardSource) -> BoardStore {
        BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 100 })
    }

    @Test func opensAndAsksForAFit() async {
        let source = FakeBoardSource()
        source.readResult = .ok(revision: 4, document: BoardDocument(elements: [rect("a")]))
        let store = store(source)
        await store.open()
        #expect(store.load == .ready)
        #expect(store.elements.map(\.id) == ["a"])
        #expect(store.sync.revision == 4)
        #expect(store.needsInitialFit)
    }

    @Test func failedReadDrawsNothing() async {
        let source = FakeBoardSource()
        source.readResult = .failed
        let store = store(source)
        await store.open()
        #expect(store.load == .failed)
        store.edit { $0.append(rect("x")) }
        #expect(store.elements.isEmpty)
    }

    @Test func editRecordsHistoryAndSaves() async {
        let source = FakeBoardSource()
        let store = store(source)
        await store.open()
        store.edit { $0.append(rect("a")) }
        #expect(store.history.canUndo)
        await store.flushSave()
        #expect(source.saves.count == 1)
        #expect(source.saves.first?.revision == 1)
        #expect(store.sync.revision == 2)
        store.undo()
        #expect(store.elements.isEmpty)
        store.redo()
        #expect(store.elements.map(\.id) == ["a"])
    }

    @Test func aGestureIsOneUndoStep() async {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let store = store(source)
        await store.open()
        store.beginChange()
        store.applyLive { $0.append(rect("a")) }
        store.applyLive { $0[0].x = 50 }
        store.endChange()
        store.undo()
        #expect(store.elements.isEmpty)
        #expect(!store.history.canUndo)
    }

    @Test func conflictStopsEditing() async {
        let source = FakeBoardSource()
        source.saveResults = [.conflict(revision: 9)]
        let store = store(source)
        await store.open()
        store.edit { $0.append(rect("a")) }
        await store.flushSave()
        #expect(store.sync.isBlocked)
        #expect(!store.canEdit)
        store.edit { $0.append(rect("b")) }
        #expect(store.elements.map(\.id) == ["a"])
        source.readResult = .ok(revision: 9, document: BoardDocument(elements: [rect("z")]))
        await store.reload()
        #expect(store.canEdit && store.elements.map(\.id) == ["z"])
    }

    @Test func boardOverTheLimitUndoesTheEdit() async {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let store = store(source)
        await store.open()
        store.edit { elements in
            for index in 0..<30 {
                elements.append(BoardElement(id: "h\(index)", type: "text", fields: ["text": .string(String(repeating: "x", count: 150_000))]))
            }
        }
        await store.flushSave()
        #expect(store.elements.isEmpty)
        #expect(store.notice == "This Canvas is full. Remove something first.")
    }

    @Test func selectionDropsWhatUndoRemoves() async {
        // The store holds its source weakly, so the test has to keep this fake alive.
        let source = FakeBoardSource()
        let store = store(source)
        await store.open()
        store.edit { $0.append(rect("a")) }
        store.select(["a"])
        store.undo()
        #expect(store.selection.isEmpty)
    }

    // MARK: Deletes stick across close and reopen

    private func server(_ ids: [String]) -> FakeBoardServer {
        FakeBoardServer(revision: 1, document: BoardDocument(elements: ids.map(rect)))
    }

    @Test func deleteThenCloseThenReopenStaysDeleted() async {
        let server = server(["a", "b"])
        let store = store(server)
        await store.open()
        store.edit { $0.removeAll { $0.id == "a" } }
        await store.flushSave() // the Canvas closes
        await store.open() // and opens again
        #expect(store.elements.map(\.id) == ["b"])
        #expect(server.document.elements.map(\.id) == ["b"])
    }

    @Test func reopeningWhileTheCloseSaveIsOnItsWayKeepsTheDelete() async {
        let server = server(["a", "b"])
        let store = store(server)
        await store.open()
        store.edit { $0.removeAll { $0.id == "a" } }
        server.holdSaves = true
        let closing = Task { await store.flushSave() }
        await server.waitForHeldSave()
        let reopening = Task { await store.open() }
        await Task.yield()
        server.releaseSave()
        await closing.value
        await reopening.value
        #expect(store.elements.map(\.id) == ["b"])
        #expect(store.sync.revision == server.revision)
        // The next edit is not "changed somewhere else".
        store.edit { $0.append(rect("c")) }
        await store.flushSave()
        #expect(!store.sync.isBlocked)
        #expect(server.document.elements.map(\.id) == ["b", "c"])
    }

    @Test func closingMidSaveAlsoSavesTheEditsMadeMeanwhile() async {
        let server = server(["a", "b"])
        let store = store(server)
        await store.open()
        store.edit { $0.removeAll { $0.id == "a" } }
        server.holdSaves = true
        let first = Task { await store.flushSave() }
        await server.waitForHeldSave()
        store.edit { $0.removeAll { $0.id == "b" } }
        let closing = Task { await store.flushSave() }
        await Task.yield()
        server.releaseSave()
        await first.value
        await closing.value
        #expect(server.document.elements.isEmpty)
        #expect(!store.sync.hasUnsavedChanges)
    }

    @Test func aSaveWhoseAnswerWasLostIsNotAConflict() async {
        let server = server(["a", "b"])
        let store = store(server)
        await store.open()
        store.edit { $0.removeAll { $0.id == "a" } }
        server.loseNextReply = true
        await store.flushSave() // written, but the app hears nothing back
        #expect(server.revision == 2)
        await store.flushSave() // sent again with the old revision
        #expect(!store.sync.isBlocked)
        #expect(store.sync.revision == 2)
        #expect(!store.sync.hasUnsavedChanges)
    }

    @Test func aLostSaveFollowedByMoreEditsIsNotAConflict() async {
        let server = server(["a", "b"])
        let store = store(server)
        await store.open()
        store.edit { $0.removeAll { $0.id == "a" } }
        server.loseNextReply = true
        await store.flushSave()
        store.edit { $0.append(rect("c")) }
        await store.flushSave()
        #expect(!store.sync.isBlocked)
        await store.flushSave()
        #expect(server.document.elements.map(\.id) == ["b", "c"])
        #expect(!store.sync.hasUnsavedChanges)
    }

    @Test func someoneElsesSaveIsStillAConflict() async {
        let server = server(["a"])
        let store = store(server)
        await store.open()
        server.revision = 2
        server.document = BoardDocument(elements: [rect("elsewhere")])
        store.edit { $0.append(rect("b")) }
        await store.flushSave()
        #expect(store.sync.isBlocked)
    }

    // MARK: Removing a design screen or flow from the board
    // The rule: only an explicit delete by the person removes a screen or flow on the server.

    private let designID = "3f2a6c1e-0b6d-4c47-9d7e-2c1f0a9b8e71"
    private let flowID = "7d1e2f3a-4b5c-4d6e-8f70-1a2b3c4d5e6f"

    private func designFrame(_ counter: Int = 1) -> BoardElement {
        BoardFactory.screenFrame(screenID: "ds-" + designID, rect: CGRect(x: 0, y: 0, width: 390, height: 844),
                                 ids: .counting(now: Double(counter)))
    }

    private func flowCard() -> BoardElement {
        BoardFactory.flowCard(flowID: flowID, rect: CGRect(x: 500, y: 0, width: 390, height: 844), ids: .counting(now: 7))
    }

    private func onBoard(_ store: BoardStore) -> BoardDesignItems { BoardDesignItems(elements: store.elements) }

    @Test func deletingAScreenFrameRemovesTheScreenAndKeepsItOffAfterReopen() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame]))
        let store = store(server)
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        #expect(server.itemCalls == [BoardItemBatch(screenIDs: [designID], deleted: true)])
        await store.open()
        // Placement offers a fresh frame for the still-listed screen; the store turns it down.
        #expect(store.isDismissed(designFrame(9)))
        #expect(store.elements.isEmpty)
    }

    @Test func aFlowCardWaitsForAYes() async {
        let card = flowCard()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [card]))
        let store = store(server)
        await store.open()
        store.requestDelete([card.id])
        #expect(store.pendingDelete == BoardDeleteRequest(elementIDs: [card.id], flowIDs: [flowID]))
        #expect(store.elements.count == 1)
        store.cancelPendingDelete()
        #expect(store.pendingDelete == nil && store.elements.count == 1)
        store.requestDelete([card.id])
        store.confirmPendingDelete()
        await store.flushSave()
        #expect(store.elements.isEmpty)
        #expect(server.itemCalls == [BoardItemBatch(flowIDs: [flowID], deleted: true)])
        #expect(store.isDismissed(flowID: flowID))
    }

    @Test func deletingOneOfTwoCopiesRemovesNothing() async {
        let first = designFrame(1), second = designFrame(2).copy(id: "copy")
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [first, second]))
        let store = store(server)
        await store.open()
        store.requestDelete([first.id])
        await store.flushSave()
        #expect(server.itemCalls.isEmpty)
        #expect(!store.isDismissed(first))
    }

    // Review item 1: placement is not an undo step, and no undo takes a placed frame away.
    @Test func undoAfterAPlacedScreenKeepsTheScreen() async {
        let server = server(["a"])
        let store = store(server)
        await store.open()
        store.edit { $0[0].x = 50 } // move a shape
        store.place { $0.append(designFrame()) } // a finished screen lands
        store.place { $0.append(flowCard()) } // and a flow
        store.undo()
        store.undo() // nothing left to undo
        #expect(onBoard(store) == BoardDesignItems(screenIDs: [designID], flowIDs: [flowID]))
        store.redo()
        #expect(onBoard(store) == BoardDesignItems(screenIDs: [designID], flowIDs: [flowID]))
        await store.flushSave()
        #expect(server.itemCalls.isEmpty)
        #expect(server.document.elements.count == 3)
    }

    @Test func placingDuringADragSurvivesCancellingIt() async {
        let server = server(["a"])
        let store = store(server)
        await store.open()
        store.beginChange()
        store.applyLive { $0[0].x = 50 }
        store.place { $0.append(designFrame()) }
        store.cancelChange()
        #expect(onBoard(store).screenIDs == [designID])
    }

    // Review item 2: a full board never turns a placement into a delete.
    @Test func placingOnAFullBoardDeletesNothing() async {
        let big = (0..<30).map { BoardElement(id: "h\($0)", type: "text", fields: ["text": .string(String(repeating: "x", count: 150_000))]) }
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: big))
        let store = store(server)
        await store.open()
        store.place { $0.append(designFrame()) }
        #expect(onBoard(store).isEmpty)
        #expect(store.notice == "This Canvas is full. Remove something first.")
        await store.flushSave()
        #expect(server.itemCalls.isEmpty)
    }

    @Test func aRolledBackEditIsNotADelete() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame]))
        let store = store(server)
        await store.open()
        store.edit { elements in
            elements.removeAll()
            for index in 0..<30 {
                elements.append(BoardElement(id: "h\(index)", type: "text", fields: ["text": .string(String(repeating: "x", count: 150_000))]))
            }
        }
        await store.flushSave()
        #expect(onBoard(store).screenIDs == [designID])
        #expect(server.itemCalls.isEmpty)
    }

    @Test func undoingAnEditThatAddedAFrameDeletesNothing() async {
        let server = server([])
        let store = store(server)
        await store.open()
        store.edit { $0.append(designFrame()) } // say, pasted
        await store.flushSave()
        store.undo()
        await store.flushSave()
        #expect(server.itemCalls.isEmpty)
    }

    // Review item 3: no delete without a saved board that dropped the frame.
    @Test func aDeleteWhoseSaveConflictedIsNeverSent() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame]))
        let store = store(server)
        await store.open()
        server.revision = 2 // someone else saved, still showing the frame
        store.requestDelete([frame.id])
        await store.flushSave()
        #expect(store.sync.isBlocked)
        await store.open() // close and reopen while conflicted
        #expect(server.itemCalls.isEmpty)
        await store.reload()
        #expect(!store.isDismissed(frame))
        store.edit { $0.append(rect("z")) }
        await store.flushSave()
        #expect(server.itemCalls.isEmpty)
        #expect(onBoard(store).screenIDs == [designID])
    }

    // Review item 4: once a delete was tried, bringing the frame back always restores the screen.
    @Test func undoAfterALostDeleteReplyRestores() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame, rect("a")]))
        server.loseItemReplies = true // the delete lands, the answer doesn't
        let store = store(server)
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        #expect(server.deletedOnServer.screenIDs == [designID])
        server.loseItemReplies = false
        store.undo()
        await store.flushSave()
        #expect(server.itemCalls.last == BoardItemBatch(screenIDs: [designID], deleted: false))
        #expect(server.deletedOnServer.isEmpty)
        #expect(onBoard(store).screenIDs == [designID])
    }

    @Test func undoDuringARetryRestores() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame]))
        server.acceptItems = false
        let store = store(server)
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        server.acceptItems = true
        store.undo()
        await store.flushSave()
        #expect(server.itemCalls.last == BoardItemBatch(screenIDs: [designID], deleted: false))
        #expect(server.deletedOnServer.isEmpty)
        #expect(!store.items.attempted.screenIDs.contains(designID))
    }

    @Test func undoBeforeTheDeleteWasSentSendsNothing() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame]))
        let store = store(server)
        await store.open()
        store.requestDelete([frame.id])
        store.undo()
        await store.flushSave()
        #expect(server.itemCalls.isEmpty)
    }

    @Test func redoOfADeleteDeletesAgain() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame]))
        let store = store(server)
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        store.undo()
        await store.flushSave()
        store.redo()
        await store.flushSave()
        #expect(server.itemCalls.map(\.deleted) == [true, false, true])
        #expect(server.deletedOnServer.screenIDs == [designID])
    }

    @Test func aRefusedDeleteIsSentAgainWithTheNextSave() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame, rect("a")]))
        server.acceptItems = false
        let store = store(server)
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        server.acceptItems = true
        store.edit { $0.removeAll { $0.id == "a" } }
        await store.flushSave()
        #expect(server.deletedOnServer.screenIDs == [designID])
        #expect(store.items.next(board: onBoard(store), saved: onBoard(store)) == nil)
    }

    // Review item 6: what the server still owes survives a relaunch.
    @Test func deletesSurviveARelaunch() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame]))
        server.acceptItems = false
        var kept = BoardItemSync()
        let first = BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 },
                               persistItems: { kept = $0 })
        await first.open()
        first.requestDelete([frame.id])
        await first.flushSave()
        #expect(kept.isDismissed(screenID: designID))
        server.acceptItems = true
        let relaunched = BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 }, items: kept)
        await relaunched.open()
        await relaunched.flushSave()
        #expect(relaunched.isDismissed(designFrame(9)))
        #expect(server.deletedOnServer.screenIDs == [designID])
    }

    @Test func flowDeleteNamesTheScreensItTakes() {
        let welcome = FlowPlan.Screen(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil)
        let shared = FlowPlan.Screen(key: "shared", name: "Shared", role: .side, from: nil, purpose: nil, samplePath: nil)
        let onboarding = StreamFlow(id: flowID, name: "Onboarding", kind: .design, status: .ready, starID: nil,
                                    plan: FlowPlan(screens: [welcome, shared], links: [], entryFrom: nil, exitTo: nil))
        let settings = StreamFlow(id: "other", name: "Settings", kind: .design, status: .ready, starID: nil,
                                  plan: FlowPlan(screens: [shared], links: [], entryFrom: nil, exitTo: nil))
        let screens = ["welcome", "shared"].map {
            StreamScreen(id: $0, name: $0, state: .built, versionID: "v", formFactor: "mobile",
                         createdAt: Date(timeIntervalSince1970: 0), updating: false, screenKey: $0)
        }
        #expect(FlowDeleteCopy.screenCount(deleting: [flowID], flows: [onboarding, settings], screens: screens) == 1)
        #expect(FlowDeleteCopy.screenCount(deleting: [flowID, "other"], flows: [onboarding, settings], screens: screens) == 2)
        #expect(FlowDeleteCopy.message(screenCount: 1) == "Its 1 screen is deleted with it.")
    }
}
