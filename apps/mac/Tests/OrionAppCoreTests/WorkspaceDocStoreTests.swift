import Foundation
import Testing
@testable import OrionAppCore

struct WorkspaceDocStoreTests {
    private func tempStore() -> WorkspaceDocStore {
        WorkspaceDocStore(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    }

    @Test func missingDocIsEmptyUntitled() {
        #expect(tempStore().load(projectID: "p1") == .empty)
        #expect(WorkspaceDoc.empty.title == "")
    }

    @Test func savesAndLoadsPerProject() throws {
        let store = tempStore()
        try store.save(WorkspaceDoc(title: "Plan", body: "Line one\nLine two"), projectID: "p1")
        #expect(store.load(projectID: "p1") == WorkspaceDoc(title: "Plan", body: "Line one\nLine two"))
        #expect(store.load(projectID: "p2") == .empty)
    }

    @Test func preservesLegacyDraftWhenAddingAndSelectingDocuments() throws {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        let legacy = WorkspaceDoc(title: "Original", body: "Existing text")
        try JSONEncoder().encode(legacy).write(to: store.root.appending(path: "p1.json"))
        var documents = store.loadDocuments(projectID: "p1")
        let first = try #require(documents.selected)
        #expect(first.doc == legacy)
        let second = documents.append(.init(title: "New", body: "Generated"))
        try store.saveDocuments(documents, projectID: "p1")
        #expect(store.loadDocuments(projectID: "p1").selected == second)
        documents.select(first.id)
        try store.saveDocuments(documents, projectID: "p1")
        #expect(store.loadDocuments(projectID: "p1").selected == first)
        #expect(store.loadDocuments(projectID: "p1").entries == [first, second])
        let legacyData = try Data(contentsOf: store.root.appending(path: "p1.json"))
        #expect(try JSONDecoder().decode(WorkspaceDoc.self, from: legacyData) == legacy)
    }

    @Test func projectIDsCannotEscapeTheFolder() throws {
        let store = tempStore()
        try store.save(WorkspaceDoc(title: "x", body: ""), projectID: "../evil")
        #expect(store.load(projectID: "../evil").title == "x")
        #expect(!FileManager.default.fileExists(atPath: store.root.deletingLastPathComponent().appending(path: "evil.json").path()))
    }
}
