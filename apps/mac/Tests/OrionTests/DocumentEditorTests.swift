import Foundation
import OrionAppCore
import SwiftUI
import Testing
import WebKit
@testable import Orion

@MainActor
struct DocumentEditorTests {
    @Test func formatsOnlyExplicitSelectionCommands() {
        #expect(SelectionFormat("Make this bold.") == .mark("bold"))
        #expect(SelectionFormat("Please change the selected text to blue") == .color("#2563eb"))
        #expect(SelectionFormat("Make the heading blue") == nil)
        #expect(SelectionFormat("Don't make it bold") == nil)
        #expect(SelectionFormat("Make this bold and italic") == nil)
    }

    @Test func bundledEditorRendersEditsAndRestoresRichDrafts() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceDocStore(root: root)
        let docs = WorkspaceDocsModel(projectID: "test", store: store)
        let source = WorkspaceDoc(title: "Plan", body: "# Scope\n\n**Hello** world\n\n- First\n- Second")
        #expect(docs.create(source))
        let entry = try #require(docs.current)
        let host = DocumentEditor(docs: docs, entry: entry, failed: .constant(false))
        let coordinator = host.makeCoordinator()
        let view = host.makeWebView(coordinator: coordinator)
        defer { DocumentEditor.dismantleNSView(view, coordinator: coordinator) }
        view.frame = CGRect(x: 0, y: 0, width: 720, height: 520)
        let deadline = ContinuousClock.now + .seconds(30)
        let probe = "document.querySelector('main h1')?.textContent === 'Scope' && document.querySelectorAll('main li').length === 2"
        while ContinuousClock.now < deadline {
            if (try? await view.evaluateJavaScript(probe) as? Bool) == true { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let rendered = try await view.evaluateJavaScript(probe) as? Bool
        try #require(rendered == true)
        _ = try await view.evaluateJavaScript("""
            const range = document.createRange()
            range.selectNodeContents(document.querySelector("main strong"))
            getSelection().removeAllRanges()
            getSelection().addRange(range)
            document.querySelector('[contenteditable]').focus()
            """)
        try await Task.sleep(for: .milliseconds(150))
        let proposal = await coordinator.formattedSelection(.color("#2563eb"), in: entry)
        let rich = try #require(proposal)
        #expect(rich.html?.contains("color:") == true)
        #expect(rich.html?.contains("<strong>") == true)
        #expect(docs.current == entry)
        #expect(docs.replace(entry, with: rich))
        #expect(store.load(projectID: "test") == rich)
        coordinator.display(try #require(docs.current), in: view)
        try await Task.sleep(for: .milliseconds(150))
        let colored = try await view.evaluateJavaScript("!!document.querySelector('main span[style*=color]')") as? Bool
        #expect(colored == true)
        _ = try await view.evaluateJavaScript("""
            const target = document.querySelector("main h1")
            target.firstChild.replaceData(0, 5, "Updated")
            """)
        for _ in 0..<50 where docs.current?.doc.body.contains("Updated") != true {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(store.load(projectID: "test").html?.contains("Updated") == true)
    }
}
