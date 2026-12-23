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
    /// The next save is written but its answer waits until `releaseSave()`.
    var holdNextReply = false
    /// The next read waits until `releaseRead()`.
    var holdNextRead = false
    var failReads = false
    /// Saves and item requests fail without reaching the server.
    var offline = false
    private var savesRunning = 0
    private(set) var mostSavesAtOnce = 0
    private var heldRead: CheckedContinuation<Void, Never>?
    /// The next save is written but its answer is lost.
    var loseNextReply = false
    var itemCalls: [BoardItemBatch] = []
    var acceptItems = true
    /// Item requests are applied but their answer is lost.
    var loseItemReplies = false
    var cancelledCalls = 0
    /// The next item request waits until `releaseItems()`.
    var holdNextItems = false
    private var heldItems: CheckedContinuation<Void, Never>?
    private(set) var deletedOnServer = BoardDesignItems()
    private var held: CheckedContinuation<Void, Never>?

    init(revision: Int, document: BoardDocument) {
        self.revision = revision
        self.document = document
    }

    func readBoard(roomID: String) async -> BoardReadResult {
        reads += 1
        if holdNextRead {
            holdNextRead = false
            await withCheckedContinuation { heldRead = $0 }
        }
        if failReads { return .failed }
        return .ok(revision: revision, document: document)
    }

    func saveBoard(roomID: String, expectedRevision: Int, document data: Data) async -> BoardSaveResult {
        savesRunning += 1
        mostSavesAtOnce = max(mostSavesAtOnce, savesRunning)
        defer { savesRunning -= 1 }
        if holdSaves { await withCheckedContinuation { held = $0 } }
        if offline { return .failed }
        guard expectedRevision == revision, let decoded = try? BoardDocument.decode(data) else {
            return .conflict(revision: revision)
        }
        revision += 1
        document = decoded
        if loseNextReply {
            loseNextReply = false
            return .failed
        }
        let written = revision
        if holdNextReply {
            holdNextReply = false
            await withCheckedContinuation { held = $0 }
        }
        return .saved(revision: written)
    }

    func setItemsDeleted(roomID: String, screenIDs: [String], flowIDs: [String], deleted: Bool) async -> Bool {
        let batch = BoardItemBatch(screenIDs: Set(screenIDs), flowIDs: Set(flowIDs), deleted: deleted)
        // Like URLSession: a cancelled task's request fails at once and never reaches the server.
        await Task.yield()
        if Task.isCancelled {
            cancelledCalls += 1
            return false
        }
        itemCalls.append(batch)
        if holdNextItems {
            holdNextItems = false
            await withCheckedContinuation { heldItems = $0 }
        }
        guard acceptItems, !offline else { return false }
        // Like `set_canvas_items_deleted`: what the saved board still shows is skipped, and still "ok".
        let shown = BoardDesignItems(elements: self.document.elements)
        deletedOnServer = deleted
            ? deletedOnServer.union(batch.items.subtracting(shown)) : deletedOnServer.subtracting(batch.items)
        return !loseItemReplies
    }

    func waitForHeldItems() async {
        await wait { heldItems != nil }
    }

    /// Gives up after a few seconds, so a request that never comes fails the test instead of hanging it.
    private func wait(_ arrived: () -> Bool) async {
        for _ in 0..<1_000 where !arrived() { try? await Task.sleep(for: .milliseconds(5)) }
        if !arrived() { Issue.record("The request never reached the server.") }
    }

    func releaseItems() {
        heldItems?.resume()
        heldItems = nil
    }

    func waitForHeldRead() async {
        await wait { heldRead != nil }
    }

    func releaseRead() {
        heldRead?.resume()
        heldRead = nil
    }

    func waitForHeldSave() async {
        await wait { held != nil }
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
        let storage = MemoryItemStorage()
        let first = BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 }, itemStorage: storage)
        await first.open()
        first.requestDelete([frame.id])
        await first.flushSave()
        #expect(storage.kept?.isDismissed(screenID: designID) == true)
        server.acceptItems = true
        let relaunched = BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 }, itemStorage: storage)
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
        #expect(FlowDeleteCopy.message(screenCount: 1) == "1 screen is deleted with it.")
        // Loose screens deleted along with the card count too, once.
        #expect(FlowDeleteCopy.screenCount(deleting: [flowID], looseScreenIDs: ["welcome", "loose"],
                                           flows: [onboarding, settings], screens: screens) == 2)
    }

    // MARK: Re-review

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    // 2: a timed retry is not cancelled by itself, so it reaches the server.
    @Test func aTimedRetryReachesTheServer() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame, rect("a")]))
        let store = BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 },
                               itemRetryDelays: [0.01, 0.01, 0.01])
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        #expect(server.deletedOnServer.screenIDs == [designID])
        server.acceptItems = false
        store.undo() // the restore is refused once
        await waitUntil { server.itemCalls.count >= 2 }
        server.acceptItems = true
        await waitUntil { server.deletedOnServer.isEmpty }
        #expect(server.deletedOnServer.isEmpty)
        #expect(server.cancelledCalls == 0)
    }

    // 3: an old pending delete is not sent on a later edit, only after a save.
    @Test func anEditSendsRestoresOnly() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame, rect("a")]))
        server.acceptItems = false
        let store = store(server)
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave() // saved, but the delete was refused
        let calls = server.itemCalls.count
        server.acceptItems = true
        store.edit { $0[0].x = 40 }
        for _ in 0..<20 { await Task.yield() }
        #expect(server.itemCalls.count == calls)
        await store.flushSave()
        #expect(server.deletedOnServer.screenIDs == [designID])
    }

    // 4: a deleted flow's own screens stay hidden while the flow is deleted, and come back with undo.
    @Test func aDeletedFlowHidesItsScreens() async {
        let card = flowCard()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [card]))
        let store = store(server)
        await store.open()
        store.requestDelete([card.id])
        store.confirmPendingDelete(flowScreens: [flowID: [designID]])
        #expect(store.isDismissed(designFrame()))
        store.undo()
        #expect(!store.isDismissed(designFrame()))
        store.redo()
        #expect(store.isDismissed(designFrame()))
    }

    // 5: undo after site flows replace a Star area doesn't bring the area back under the cards.
    @Test func undoAfterSiteFlowsKeepsTheStarAreaGone() async {
        let star = "5a6b7c8d-9e0f-4a1b-8c2d-3e4f5a6b7c8d"
        let site = "6b7c8d9e-0f1a-4b2c-9d3e-4f5a6b7c8d9e"
        let area = BoardFactory.frame(rect: CGRect(x: 0, y: 0, width: 960, height: 640), name: "Star", ids: .counting(now: 3))
            .copy(id: "star-section-" + star)
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [area, rect("a")]))
        let store = store(server)
        await store.open()
        store.edit { $0[1].y = 900 } // something the person does
        let ids = store.ids
        store.place { elements in
            if let next = SiteFlowPlacement.place(starID: star, flowIDs: [site], elements: elements, ids: ids) { elements = next }
        }
        store.undo()
        let liveArea = store.elements.first { $0.id == area.id && !$0.isDeleted }
        #expect(liveArea == nil)
        #expect(BoardDesignItems(elements: store.elements).flowIDs == [site])
        #expect(store.elements.first { $0.id == "a" }?.y == 0) // the person's own edit was undone
    }

    // Low: another copy of the card stays, so nothing is asked and nothing removed.
    @Test func deletingOneOfTwoFlowCardsAsksNothing() async {
        let card = flowCard(), copy = flowCard().copy(id: "card-copy")
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [card, copy]))
        let store = store(server)
        await store.open()
        store.requestDelete([card.id])
        #expect(store.pendingDelete == nil)
        #expect(store.elements.map(\.id) == ["card-copy"])
        await store.flushSave()
        #expect(server.itemCalls.isEmpty)
    }

    // Low: closing the Canvas drops the question; loose screens deleted with the card are listed.
    @Test func thePendingFlowQuestionEndsWithTheCanvasAndListsLooseScreens() async {
        let card = flowCard(), frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [card, frame]))
        let store = store(server)
        await store.open()
        store.requestDelete([card.id, frame.id])
        #expect(store.pendingDelete?.screenIDs == [designID])
        await store.open() // the Canvas closed and opened again
        #expect(store.pendingDelete == nil)
        #expect(store.elements.count == 2)
    }

    // Low: saved per account as well as per chat; nothing saved before the account is known.
    @Test func itemsAreKeptPerAccount() throws {
        let defaults = try #require(UserDefaults(suiteName: "board-items-\(UUID().uuidString)"))
        var account: String? = nil
        let store = BoardItemSyncStore(defaults: defaults, site: "orion.test", roomID: "room") { account }
        var items = BoardItemSync()
        items.explicitlyDeleted(BoardDesignItems(screenIDs: [designID]), board: BoardDesignItems())
        store.save(items)
        #expect(store.load() == nil)
        account = "alice"
        store.save(items)
        #expect(store.load() == items)
        account = "bob"
        #expect(store.load() == BoardItemSync())
        #expect(BoardItemSyncStore.key(site: "orion.test", account: "alice", roomID: "room")
                != BoardItemSyncStore.key(site: "orion.test", account: "bob", roomID: "room"))
    }

    // MARK: Leftovers from the delete fixes

    private func welcomeScreen() -> StreamScreen {
        StreamScreen(id: designID, name: "Welcome", state: .built, versionID: "v", formFactor: "mobile",
                     createdAt: Date(timeIntervalSince1970: 0), updating: false, screenKey: "welcome")
    }

    private func onboardingFlow() -> StreamFlow {
        let welcome = FlowPlan.Screen(key: "welcome", name: "Welcome", role: .main, from: nil, purpose: nil, samplePath: nil)
        return StreamFlow(id: flowID, name: "Onboarding", kind: .design, status: .ready, starID: nil,
                          plan: FlowPlan(screens: [welcome], links: [], entryFrom: nil, exitTo: nil))
    }

    // The screens and flows lists refresh separately, so restored screens can be listed before their flow.
    @Test func undoingAFlowDeleteAddsNoLooseScreens() async {
        let card = flowCard()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [card]))
        let store = store(server)
        await store.open()
        store.requestDelete([card.id])
        store.confirmPendingDelete(flowScreens: [flowID: [designID]])
        await store.flushSave()
        store.undo()
        await store.flushSave()
        #expect(store.missingFrames(screens: [welcomeScreen()], flows: []).isEmpty)
        #expect(store.missingFrames(screens: [welcomeScreen()], flows: [onboardingFlow()]).isEmpty)
        #expect(store.elements.map(\.id) == [card.id])
    }

    @Test func undoKeepsASidewaysMoveAfterSiteCardsArePlaced() async {
        let star = "5a6b7c8d-9e0f-4a1b-8c2d-3e4f5a6b7c8d"
        let area = BoardFactory.frame(rect: CGRect(x: 0, y: 0, width: 960, height: 640), name: "Star", ids: .counting(now: 3))
            .copy(id: "star-section-" + star)
        func shape(_ id: String, x: Double) -> BoardElement {
            var element = rect(id)
            element.x = x
            return element
        }
        // "right" moves further right; "crossed" comes over from left of the area.
        let server = FakeBoardServer(revision: 1, document: BoardDocument(
            elements: [area, shape("right", x: 1100), shape("crossed", x: -500)]))
        let store = store(server)
        await store.open()
        func x(_ id: String) -> Double? { store.elements.first { $0.id == id }?.x }
        store.edit { $0[1].x = 1500; $0[2].x = 2000 }
        store.placeSiteFlows(starID: star, flowIDs: ["6b7c8d9e-0f1a-4b2c-9d3e-4f5a6b7c8d9e"])
        #expect(x("right") == 1820 && x("crossed") == 2320) // pushed by the 320 the card gained
        store.undo()
        #expect(x("right") == 1420) // where it was, pushed like the rest
        #expect(x("crossed") == -500) // left of the area, so never pushed
        store.redo()
        #expect(x("right") == 1820 && x("crossed") == 2320)
    }

    @Test func deletingAFlowRemovesItsScreensOwnFrames() async {
        let card = flowCard(), own = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [card, own, rect("a")]))
        let store = store(server)
        await store.open()
        store.requestDelete([card.id])
        store.confirmPendingDelete(flowScreens: [flowID: [designID]])
        #expect(store.elements.map(\.id) == ["a"])
        await store.flushSave()
        #expect(server.deletedOnServer == BoardDesignItems(screenIDs: [designID], flowIDs: [flowID]))
        store.undo()
        #expect(store.elements.map(\.id) == [card.id, own.id, "a"])
        await store.flushSave()
        #expect(server.deletedOnServer.isEmpty)
        store.redo()
        #expect(store.elements.map(\.id) == ["a"])
    }

    @Test func aDeleteIsNotHeldUpByARestoreInFlight() async {
        let otherID = "9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d"
        let first = designFrame()
        let second = BoardFactory.screenFrame(screenID: "ds-" + otherID, rect: CGRect(x: 900, y: 0, width: 390, height: 844),
                                              ids: .counting(now: 4)).copy(id: "second")
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [first, second]))
        let store = store(server)
        await store.open()
        store.requestDelete([first.id])
        await store.flushSave()
        server.holdNextItems = true
        store.undo() // the restore is on its way
        await server.waitForHeldItems()
        store.requestDelete([second.id])
        await store.flushSave() // saved while the restore is still out
        server.releaseItems()
        await waitUntil { server.deletedOnServer.screenIDs == [otherID] }
        #expect(server.deletedOnServer.screenIDs == [otherID])
    }

    @Test func aTimedRetrySendsARefusedDelete() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame]))
        server.acceptItems = false
        let store = BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 },
                               itemRetryDelays: [0.05, 0.05])
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        await store.flushSave() // closing the Canvas keeps the retry
        server.acceptItems = true
        await waitUntil { !server.deletedOnServer.isEmpty }
        #expect(server.deletedOnServer.screenIDs == [designID])
        #expect(server.cancelledCalls == 0)
    }

    @Test func aSavedBoardGetsFreshRetries() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame, rect("a")]))
        server.acceptItems = false
        let store = BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 },
                               itemRetryDelays: [0.01, 0.01])
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        await waitUntil { server.itemCalls.count == 3 } // the delete and both retries, all refused
        #expect(server.itemCalls.count == 3)
        store.edit { $0.removeAll { $0.id == "a" } }
        await store.flushSave() // refused once more
        server.acceptItems = true
        await waitUntil { !server.deletedOnServer.isEmpty }
        #expect(server.deletedOnServer.screenIDs == [designID])
    }

    @Test func aTimedRetrySendsNoDeleteWhileTheBoardIsConflicted() async {
        let frame = designFrame()
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [frame, rect("a")]))
        server.acceptItems = false
        let store = BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 },
                               itemRetryDelays: [0.05])
        await store.open()
        store.requestDelete([frame.id])
        await store.flushSave()
        server.revision += 1 // someone else saved
        store.edit { $0.removeAll { $0.id == "a" } }
        await store.flushSave()
        #expect(store.sync.isBlocked)
        server.acceptItems = true
        try? await Task.sleep(for: .milliseconds(150))
        #expect(server.deletedOnServer.isEmpty)
    }

    // MARK: Deletes held back until the board is saved

    private let otherID = "9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d"

    private func otherFrame() -> BoardElement {
        BoardFactory.screenFrame(screenID: "ds-" + otherID, rect: CGRect(x: 900, y: 0, width: 390, height: 844),
                                 ids: .counting(now: 4)).copy(id: "second")
    }

    private func retryingStore(_ server: FakeBoardServer, _ delays: [Double] = [0.05, 0.05, 0.05]) -> BoardStore {
        BoardStore(roomID: "main", source: server, ids: .counting(now: 1), clock: { 100 }, itemRetryDelays: delays)
    }

    private func pause(_ milliseconds: Int = 250) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    @Test func aRedoWhileTheUndoSaveReplyIsOutStillDeletes() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.acceptItems = false
        let store = retryingStore(server, [0.1, 0.1, 0.1])
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        store.undo()
        server.holdNextReply = true // the server has the frame again; this Mac doesn't know yet
        let saving = Task { await store.flushSave() }
        await server.waitForHeldSave()
        store.redo()
        server.acceptItems = true
        await pause(400) // the retry fires while the answer is still out
        server.releaseSave()
        await saving.value
        await store.flushSave()
        await waitUntil { server.deletedOnServer.screenIDs == [designID] }
        #expect(server.document.elements.isEmpty)
        #expect(server.deletedOnServer.screenIDs == [designID])
    }

    @Test func aRedoAfterALostUndoSaveReplyStillDeletes() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.acceptItems = false
        let store = retryingStore(server, [0.1, 0.1, 0.1])
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        store.undo()
        server.loseNextReply = true
        await store.flushSave() // written, answer lost: the store waits to try again
        store.redo()
        server.acceptItems = true
        await pause(400)
        await store.flushSave()
        await store.flushSave()
        await waitUntil { server.deletedOnServer.screenIDs == [designID] }
        #expect(server.document.elements.isEmpty)
        #expect(server.deletedOnServer.screenIDs == [designID])
    }

    /// Two screens and a shape. The first screen's undone delete is still restoring, and the second one
    /// has been deleted and saved since, so the running request has been asked to send deletes.
    private func restoreInFlightWithADeleteDue() async -> (FakeBoardServer, BoardStore) {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame(), otherFrame(), rect("a")]))
        let store = retryingStore(server, [])
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        server.holdNextItems = true
        store.undo()
        await server.waitForHeldItems()
        store.requestDelete(["second"])
        await store.flushSave()
        return (server, store)
    }

    @Test func aRestoreInFlightSendsNoDeleteOnceConflicted() async {
        let (server, store) = await restoreInFlightWithADeleteDue()
        server.revision += 1 // someone else saved
        store.edit { $0.removeAll { $0.id == "a" } }
        await store.flushSave()
        #expect(store.sync.isBlocked)
        let calls = server.itemCalls.count
        server.releaseItems()
        await pause()
        #expect(server.itemCalls.count == calls)
        await store.reload() // the next read sends it
        await waitUntil { server.deletedOnServer.screenIDs == [otherID] }
        #expect(server.deletedOnServer.screenIDs == [otherID])
    }

    @Test func aRestoreInFlightSendsNoDeleteWhileReloading() async {
        let (server, store) = await restoreInFlightWithADeleteDue()
        server.holdNextRead = true
        let opening = Task { await store.open() }
        await server.waitForHeldRead()
        let calls = server.itemCalls.count
        server.releaseItems()
        await pause()
        #expect(server.itemCalls.count == calls)
        server.releaseRead()
        await opening.value
        await waitUntil { server.deletedOnServer.screenIDs == [otherID] }
        #expect(server.deletedOnServer.screenIDs == [otherID])
    }

    @Test func aDeleteHeldBackByAnUnsavedEditGoesWithTheNextSave() async {
        let (server, store) = await restoreInFlightWithADeleteDue()
        store.edit { $0.removeAll { $0.id == "a" } } // not saved yet
        let calls = server.itemCalls.count
        server.releaseItems()
        await pause(100)
        #expect(server.itemCalls.count == calls)
        await store.flushSave()
        await waitUntil { server.deletedOnServer.screenIDs == [otherID] }
        #expect(server.deletedOnServer.screenIDs == [otherID])
    }

    // MARK: Deleting a flow again while the lists catch up

    /// A flow card and its screen's own frame, deleted once and brought back.
    private func deletedAndUndoneFlow() async -> (FakeBoardServer, BoardStore) {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [flowCard(), designFrame()]))
        let store = store(server)
        await store.open()
        store.requestDelete([flowCard().id])
        store.confirmPendingDelete(flowScreens: [flowID: [designID]])
        await store.flushSave()
        store.undo()
        await store.flushSave()
        await waitUntil { server.deletedOnServer.isEmpty }
        return (server, store)
    }

    private func deleteCard(_ store: BoardStore, flows: [StreamFlow], screens: [StreamScreen]) {
        store.requestDelete([flowCard().id])
        let request = store.pendingDelete
        let remembered = store.restoredFlowScreens
        #expect(FlowDeleteCopy.screenCount(deleting: request?.flowIDs ?? [], looseScreenIDs: [], flows: flows,
                                           screens: screens, remembered: remembered) == 1)
        store.confirmPendingDelete(flowScreens: FlowDeleteCopy.takenScreens(
            deleting: request?.flowIDs ?? [], flows: flows, screens: screens, remembered: remembered))
    }

    @Test func aFlowDeletedAgainBeforeItIsListedStillTakesItsScreens() async {
        let (server, store) = await deletedAndUndoneFlow()
        deleteCard(store, flows: [], screens: [welcomeScreen()])
        #expect(store.elements.isEmpty)
        await store.flushSave()
        await waitUntil { server.deletedOnServer.screenIDs == [designID] }
        #expect(server.deletedOnServer == BoardDesignItems(screenIDs: [designID], flowIDs: [flowID]))
    }

    /// The flow took `designID` once and was brought back. Since then `otherID` claimed its key, so
    /// `designID` is a loose screen of its own. Returns what deleting the flow takes from memory.
    private func takenFromStaleMemory(flows: [StreamFlow], screens: [StreamScreen]) async -> Set<String> {
        let (_, store) = await deletedAndUndoneFlow()
        let taken = FlowDeleteCopy.takenScreens(deleting: [flowID], flows: flows, screens: screens,
                                                remembered: store.restoredFlowScreens)
        store.requestDelete([flowCard().id])
        store.confirmPendingDelete(flowScreens: taken)
        #expect(store.elements.map(\.id) == [designFrame().id]) // its own frame stays
        return taken.values.reduce(into: []) { $0.formUnion($1) }
    }

    private func screen(_ id: String, key: String?) -> StreamScreen {
        StreamScreen(id: id, name: "n", state: .built, versionID: "v", formFactor: "mobile",
                     createdAt: Date(timeIntervalSince1970: 0), updating: false, screenKey: key)
    }

    @Test func staleMemoryWithNoFlowListTakesNothing() async {
        let taken = await takenFromStaleMemory(
            flows: [], screens: [screen(designID, key: nil), screen(otherID, key: "welcome")])
        #expect(taken.isEmpty)
    }

    @Test func staleMemoryWithNoScreenListTakesNothing() async {
        let taken = await takenFromStaleMemory(flows: [onboardingFlow()], screens: [])
        #expect(taken.isEmpty)
    }

    @Test func staleMemoryWithBothListedTakesOnlyTheNewScreen() async {
        let taken = await takenFromStaleMemory(
            flows: [onboardingFlow()], screens: [screen(designID, key: nil), screen(otherID, key: "welcome")])
        #expect(taken == [otherID])
    }

    @Test func aScreenAListedFlowUsesIsNotTakenFromMemory() {
        let other = StreamFlow(id: "other", name: "Other", kind: .design, status: .ready, starID: nil,
                               plan: onboardingFlow().plan)
        let taken = FlowDeleteCopy.takenScreens(deleting: [flowID], flows: [other], screens: [welcomeScreen()],
                                                remembered: [flowID: [designID]])
        #expect(taken.isEmpty)
    }

    @Test func memoryIsNotUsedOnceTheFlowHasBeenListedAgain() async {
        let (_, store) = await deletedAndUndoneFlow()
        #expect(store.restoredFlowScreens == [flowID: [designID]])
        store.noteServerLive(BoardDesignItems(screenIDs: [designID], flowIDs: [flowID]))
        #expect(store.restoredFlowScreens.isEmpty)
    }

    @Test func aListFromBeforeTheRestoreLandedKeepsTheMemory() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [flowCard()]))
        let store = store(server)
        await store.open()
        store.requestDelete([flowCard().id])
        store.confirmPendingDelete(flowScreens: [flowID: [designID]])
        await store.flushSave()
        server.holdNextItems = true
        store.undo()
        await server.waitForHeldItems() // the restore isn't in yet
        store.noteServerLive(BoardDesignItems(screenIDs: [designID], flowIDs: [flowID])) // not refreshed since
        #expect(store.restoredFlowScreens == [flowID: [designID]])
        server.releaseItems()
    }

    @Test func aListedScreenTheFlowNoLongerUsesKeepsItsFrame() {
        let other = StreamScreen(id: otherID, name: "Other", state: .built, versionID: "v", formFactor: "mobile",
                                 createdAt: Date(timeIntervalSince1970: 0), updating: false, screenKey: "other")
        let taken = FlowDeleteCopy.takenScreens(deleting: [flowID], flows: [onboardingFlow()],
                                                screens: [welcomeScreen(), other], remembered: [flowID: [otherID]])
        #expect(taken == [flowID: [designID]])
    }

    @Test func undoPutsMovedAndDeletedThingsBesideNewSiteCards() async {
        let star = "5a6b7c8d-9e0f-4a1b-8c2d-3e4f5a6b7c8d"
        let area = BoardFactory.frame(rect: CGRect(x: 0, y: 0, width: 960, height: 640), name: "Star", ids: .counting(now: 3))
            .copy(id: "star-section-" + star)
        func shape(_ id: String) -> BoardElement {
            var element = rect(id)
            element.x = 1100
            return element
        }
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [area, shape("moved"), shape("gone")]))
        let store = store(server)
        await store.open()
        func x(_ id: String) -> Double? { store.elements.first { $0.id == id }?.x }
        store.edit { $0[1].x = -500 } // moved left, out of the way
        store.requestDelete(["gone"])
        store.placeSiteFlows(starID: star, flowIDs: [flowID])
        store.undo()
        #expect(x("gone") == 1420) // not under the new card
        store.undo()
        #expect(x("moved") == 1420)
        store.redo()
        #expect(x("moved") == -500)
    }

    // MARK: Retries

    @Test func onlyOneRetryIsPendingAtATime() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.acceptItems = false
        // A second retry would use the short delay and show up at once.
        let store = retryingStore(server, [5, 0.01])
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        store.undo() // the restore is refused while the delete's retry is pending
        await waitUntil { server.itemCalls.count == 2 }
        await pause(150)
        #expect(server.itemCalls.count == 2)
    }

    @Test func retriesStopWhenTheyRunOut() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.acceptItems = false
        let store = retryingStore(server, [0.01, 0.01, 0.01])
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        await waitUntil { server.itemCalls.count == 4 }
        await pause()
        for _ in 0..<5 { await store.flushSave() } // nothing new saved, so no fresh retries
        await pause()
        #expect(server.itemCalls.count == 4)
    }

    @Test func aDeleteUndoneBeforeItsRetryKeepsTheScreen() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.acceptItems = false
        let store = retryingStore(server)
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        store.undo()
        server.acceptItems = true
        await pause()
        #expect(server.deletedOnServer.isEmpty)
    }

    @Test func anUndoMadeOfflineBringsTheScreenBackLater() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.loseItemReplies = true
        let store = retryingStore(server)
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        #expect(server.deletedOnServer.screenIDs == [designID])
        server.offline = true
        server.loseItemReplies = false
        store.undo()
        await store.flushSave()
        await pause()
        server.offline = false
        store.retrySave()
        await store.flushSave()
        await waitUntil { server.deletedOnServer.isEmpty }
        #expect(server.deletedOnServer.isEmpty)
    }

    @Test func anUndoWhileARetryIsInFlightBringsTheScreenBack() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.acceptItems = false
        let store = retryingStore(server)
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        server.acceptItems = true
        server.holdNextItems = true
        await server.waitForHeldItems() // the retried delete
        store.undo()
        server.releaseItems()
        await store.flushSave()
        await waitUntil { server.deletedOnServer.isEmpty && server.itemCalls.last?.deleted == false }
        #expect(server.deletedOnServer.isEmpty)
    }

    @Test func aRetryLeavesAScreenAnotherMacShowsAgain() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.acceptItems = false
        let store = retryingStore(server)
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        let theirs = designFrame().copy(id: "theirs")
        server.document = BoardDocument(elements: [theirs])
        server.revision += 1
        server.acceptItems = true
        await pause()
        #expect(server.deletedOnServer.isEmpty)
        await store.open()
        await pause()
        #expect(server.deletedOnServer.isEmpty)
        #expect(store.elements.map(\.id) == ["theirs"])
        #expect(store.items.deleted.isEmpty)
    }

    @Test func aRetrySendsNothingDuringAReloadOrAfterAFailedOne() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.acceptItems = false
        let store = retryingStore(server)
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        let calls = server.itemCalls.count
        server.acceptItems = true
        server.holdNextRead = true
        let opening = Task { await store.open() }
        await server.waitForHeldRead()
        await pause()
        #expect(server.itemCalls.count == calls)
        server.failReads = true
        server.releaseRead()
        await opening.value
        await pause()
        #expect(store.load == .failed)
        #expect(server.itemCalls.count == calls)
    }

    @Test func aRestoreDoesNotWaitForAPendingRetry() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        server.loseItemReplies = true
        let store = retryingStore(server, [30])
        await store.open()
        store.requestDelete([designFrame().id])
        await store.flushSave()
        server.loseItemReplies = false
        store.undo()
        await store.flushSave()
        await waitUntil { server.deletedOnServer.isEmpty }
        #expect(server.deletedOnServer.isEmpty)
    }

    // MARK: Saving while a delete request is slow

    /// Its saves come due by themselves.
    private func liveStore(_ server: FakeBoardServer) -> BoardStore {
        BoardStore(roomID: "main", source: server, ids: .counting(now: 1))
    }

    @Test func anEditDuringASlowDeleteRequestIsSaved() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame(), rect("a"), rect("b")]))
        let store = liveStore(server)
        await store.open()
        server.holdNextItems = true
        store.requestDelete([designFrame().id])
        await server.waitForHeldItems()
        store.edit { $0.removeAll { $0.id == "a" } }
        await waitUntil { server.document.elements.map(\.id) == ["b"] }
        #expect(server.document.elements.map(\.id) == ["b"])
        server.releaseItems()
        #expect(server.mostSavesAtOnce == 1)
    }

    @Test func aSecondDeleteDuringASlowDeleteRequestGoesToo() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame(), otherFrame()]))
        let store = liveStore(server)
        await store.open()
        server.holdNextItems = true
        store.requestDelete([designFrame().id])
        await server.waitForHeldItems()
        store.requestDelete(["second"])
        await waitUntil { server.document.elements.isEmpty }
        server.releaseItems()
        await waitUntil { server.deletedOnServer.screenIDs == [designID, otherID] }
        #expect(server.deletedOnServer.screenIDs == [designID, otherID])
    }

    @Test func savesStayOneAtATimeWhileADeleteRequestIsSlow() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame(), rect("a"), rect("b")]))
        let store = store(server)
        await store.open()
        server.holdNextItems = true
        store.requestDelete([designFrame().id])
        let first = Task { await store.flushSave() }
        await server.waitForHeldItems()
        server.holdNextReply = true
        store.edit { $0.removeAll { $0.id == "a" } }
        let second = Task { await store.flushSave() }
        await server.waitForHeldSave()
        store.edit { $0.removeAll { $0.id == "b" } }
        let third = Task { await store.flushSave() }
        await pause(50)
        server.releaseSave()
        server.releaseItems()
        await first.value
        await second.value
        await third.value
        #expect(server.mostSavesAtOnce == 1)
        #expect(server.document.elements.isEmpty)
        #expect(store.sync.phase == .clean)
    }

    // The server skips what its board shows but still says "ok", so that answer can't be taken as done
    // when a save showing the screen went out while the request did.
    @Test func aDeleteAnsweredAfterANewerSaveShowedItsScreenIsSentAgain() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame()]))
        let store = store(server)
        await store.open()
        server.holdNextItems = true
        store.requestDelete([designFrame().id])
        let first = Task { await store.flushSave() }
        await server.waitForHeldItems()
        store.undo()
        let undone = Task { await store.flushSave() }
        await waitUntil { server.document.elements.count == 1 }
        store.redo() // not saved yet
        server.releaseItems() // the delete lands on a board that shows the frame
        await first.value
        await undone.value
        await store.flushSave()
        await waitUntil { server.deletedOnServer.screenIDs == [designID] }
        #expect(server.document.elements.isEmpty)
        #expect(server.deletedOnServer.screenIDs == [designID])
    }

    // MARK: Held-back deletes still go

    @Test func closingWhileEditedDuringASaveSendsTheDelete() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame(), rect("a")]))
        let store = store(server)
        await store.open()
        store.requestDelete([designFrame().id])
        server.holdNextReply = true
        let saving = Task { await store.flushSave() }
        await server.waitForHeldSave()
        store.edit { $0[0].x = 901 }
        let closing = Task { await store.flushSave() }
        await pause(50)
        server.releaseSave()
        await saving.value
        await closing.value
        #expect(server.deletedOnServer.screenIDs == [designID])
        #expect(store.sync.phase == .clean)
    }

    @Test func aDeleteHeldBackAtQuitIsSentOnTheNextOpen() async {
        let server = FakeBoardServer(revision: 1, document: BoardDocument(elements: [designFrame(), rect("a")]))
        let storage = MemoryItemStorage()
        func launch() -> BoardStore {
            BoardStore(roomID: "main", source: server, ids: .counting(now: 1), itemStorage: storage)
        }
        var store: BoardStore? = launch()
        await store?.open()
        server.holdNextReply = true
        store?.requestDelete([designFrame().id])
        await server.waitForHeldSave() // it saved by itself
        store?.edit { $0[0].x = 901 }
        server.releaseSave()
        await pause(50)
        #expect(server.deletedOnServer.isEmpty) // held back: the edit isn't saved
        store = nil // quit before it is
        await launch().open()
        #expect(server.deletedOnServer.screenIDs == [designID])
    }
}

@MainActor
final class MemoryItemStorage: BoardItemStorage {
    var kept: BoardItemSync?
    func load() -> BoardItemSync? { kept ?? BoardItemSync() }
    func save(_ items: BoardItemSync) { kept = items }
}
