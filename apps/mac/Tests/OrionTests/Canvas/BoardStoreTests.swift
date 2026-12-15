import CoreGraphics
import Foundation
import OrionAppCore
import Testing
@testable import Orion

@MainActor
final class FakeBoardSource: BoardSource {
    var readResult: BoardReadResult = .ok(revision: 1, document: BoardDocument())
    /// Reads that fail before `readResult` is answered, like a page that is still loading.
    var failuresFirst = 0
    var reads = 0
    var saveResults: [BoardSaveResult] = []
    var saves: [(revision: Int, document: BoardDocument)] = []

    func readBoard(roomID: String) async -> BoardReadResult {
        reads += 1
        return reads <= failuresFirst ? .failed : readResult
    }

    func saveBoard(roomID: String, expectedRevision: Int, document: Data) async -> BoardSaveResult {
        if let decoded = try? BoardDocument.decode(document) { saves.append((expectedRevision, decoded)) }
        return saveResults.isEmpty ? .saved(revision: expectedRevision + 1) : saveResults.removeFirst()
    }
}

@MainActor
struct BoardStoreTests {
    private func rect(_ id: String) -> BoardElement {
        BoardElement(id: id, type: "rectangle", fields: ["x": .int(0), "y": .int(0), "width": .int(10), "height": .int(10)])
    }

    private func store(_ source: FakeBoardSource) -> BoardStore {
        BoardStore(roomID: "main", source: source, ids: .counting(now: 1), clock: { 100 }, retryDelays: [.zero, .zero])
    }

    @Test func retriesWhileThePageIsStillLoading() async {
        let source = FakeBoardSource()
        source.failuresFirst = 2
        source.readResult = .ok(revision: 3, document: BoardDocument(elements: [rect("a")]))
        let store = store(source)
        await store.open()
        #expect(store.load == .ready)
        #expect(store.elements.map(\.id) == ["a"])
        #expect(source.reads == 3)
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
        #expect(source.reads == 3)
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
}
