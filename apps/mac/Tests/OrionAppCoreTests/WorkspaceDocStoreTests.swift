import Foundation
import Testing
@testable import OrionAppCore

struct WorkspaceDocStoreTests {
    private func tempStore() -> WorkspaceDocStore {
        WorkspaceDocStore(root: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    }

    /// "I said onboarding plan, not avoidance plan": the fixed doc takes the bot's new title.
    @Test func aWalyRevisionTakesItsNewTitleButNeverBlanksIt() {
        let doc = WorkspaceDoc(title: "Avoidance Plan", body: "old", html: "<p>old</p>")
        let renamed = doc.revised(by: WorkspaceDoc(title: "Fintech Onboarding Plan", body: "new", html: "<p>new</p>"))
        #expect(renamed.title == "Fintech Onboarding Plan")
        #expect(renamed.body == "new")
        #expect(renamed.html == "<p>new</p>")
        #expect(doc.revised(by: WorkspaceDoc(title: "  ", body: "new")).title == "Avoidance Plan")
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

    @Test func anEditTimeRoundTripsWithTheDraft() throws {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var drafts = WorkspaceDocuments()
        let created = drafts.append(WorkspaceDoc(title: "Plan", body: "one"))
        try store.saveDocuments(drafts, projectID: "p1")
        let loaded = try #require(store.loadDocuments(projectID: "p1").entries.first)
        #expect(loaded.updatedAt == created.updatedAt)
        #expect(loaded.doc.body == "one")
    }

    @Test func projectIDsCannotEscapeTheFolder() throws {
        let store = tempStore()
        try store.save(WorkspaceDoc(title: "x", body: ""), projectID: "../evil")
        #expect(store.load(projectID: "../evil").title == "x")
        #expect(!FileManager.default.fileExists(atPath: store.root.deletingLastPathComponent().appending(path: "evil.json").path()))
    }
}

extension WorkspaceDocStoreTests {
    @Test func creationOrderSearchAndCyclingSurviveRename() throws {
        var drafts = WorkspaceDocuments()
        #expect(drafts.neighbor(.next) == nil)
        let first = drafts.append(.empty)
        drafts.newDocument()
        let second = try #require(drafts.selected)
        drafts.newDocument()
        let third = try #require(drafts.selected)
        #expect(drafts.entries.map(\.title) == ["Untitled", "Untitled 2", "Untitled 3"])
        #expect(drafts.rename(second.id, to: "  Project brief ") == true)
        #expect(drafts.rename(second.id, to: "  ") == false)
        #expect(drafts.matching("BRIEF").map(\.id) == [second.id])
        #expect(drafts.matching("").map(\.id) == [first.id, second.id, third.id])
        #expect(drafts.neighbor(.next) == first)
        drafts.select(first.id)
        #expect(drafts.neighbor(.previous) == third)
        #expect(drafts.neighbor(.next)?.title == "Project brief")
        drafts.newDocument()
        #expect(drafts.selected?.title == "Untitled 2")
    }

    @Test func deletingKeepsSelectionOrOpensNearestSurvivor() throws {
        var drafts = WorkspaceDocuments()
        let first = drafts.append(.init(title: "A", body: "Keep me"))
        let second = drafts.append(.init(title: "B", body: ""))
        let third = drafts.append(.init(title: "C", body: ""))
        drafts.select(second.id)
        #expect(drafts.delete(second.id) == true)
        #expect(drafts.selected == third)
        #expect(drafts.delete(third.id) == true)
        #expect(drafts.selected == first)
        drafts.newDocument()
        let selected = try #require(drafts.selected)
        #expect(drafts.delete(first.id) == true)
        #expect(drafts.selected == selected)
        #expect(drafts.delete(first.id) == false)
        #expect(drafts.delete(selected.id) == true)
        #expect(drafts.selected?.title == "Untitled")
        #expect(drafts.selected?.id != selected.id)
        #expect(drafts.neighbor(.next) == drafts.selected)
    }

    @Test func lastOpenIsIndependentPerProject() throws {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.root) }
        var drafts = WorkspaceDocuments()
        let first = drafts.append(.init(title: "First", body: "One"))
        let last = drafts.append(.init(title: "Second", body: "Two"))
        try store.saveDocuments(drafts, projectID: "a")
        drafts.select(first.id)
        try store.saveDocuments(drafts, projectID: "b")
        #expect(store.loadDocuments(projectID: "a").selected == last)
        #expect(store.loadDocuments(projectID: "b").selected == first)
    }
}
