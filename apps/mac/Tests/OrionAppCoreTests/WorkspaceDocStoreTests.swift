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

    @Test func projectIDsCannotEscapeTheFolder() throws {
        let store = tempStore()
        try store.save(WorkspaceDoc(title: "x", body: ""), projectID: "../evil")
        #expect(store.load(projectID: "../evil").title == "x")
        #expect(!FileManager.default.fileExists(atPath: store.root.deletingLastPathComponent().appending(path: "evil.json").path()))
    }
}
