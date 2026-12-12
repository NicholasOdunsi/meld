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

    /// WebKit takes file drags itself, so a PDF dropped on an open doc did nothing.
    /// Documents now open as their own doc; pictures still go into the editor.
    @Test func aDroppedDocumentOpensButAPictureGoesIntoTheEditor() {
        let pdf = URL(filePath: "/tmp/Invoice 2.pdf")
        let png = URL(filePath: "/tmp/logo.png")
        let notes = URL(filePath: "/tmp/notes.md")
        #expect(DocsWebView.documentURL(in: [pdf]) == pdf)
        #expect(DocsWebView.documentURL(in: [png, notes]) == notes)
        #expect(DocsWebView.documentURL(in: [png]) == nil)
        #expect(DocsWebView.documentURL(in: [URL(string: "https://example.com/a.pdf")].compactMap { $0 }) == nil)
        #expect(DocsWebView.documentURL(in: []) == nil)
    }

    @Test func unreadableImportUsesAnEmptyEditorPlaceholder() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let docs = WorkspaceDocsModel(projectID: "test", store: WorkspaceDocStore(root: root))
        var draft = WorkspaceDoc(title: "Scan", body: "")
        draft.importFailed = true
        #expect(docs.create(draft))
        let entry = try #require(docs.current)
        let host = DocumentEditor(docs: docs, entry: entry, failed: .constant(false))
        let coordinator = host.makeCoordinator()
        let view = host.makeWebView(coordinator: coordinator)
        defer { DocumentEditor.dismantleNSView(view, coordinator: coordinator) }
        let probe = "document.querySelector('main p.is-empty')?.dataset.placeholder"
        let message = "No readable text was found. You can type here."
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if (try? await view.evaluateJavaScript(probe) as? String) == message { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let placeholder = try await view.evaluateJavaScript(probe) as? String
        #expect(placeholder == message)
        #expect(docs.current?.doc.body.isEmpty == true)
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

        // Simulate switching before the next autosave message reaches Swift.
        view.configuration.userContentController.removeScriptMessageHandler(forName: "docs")
        _ = try await view.evaluateJavaScript("""
            document.querySelector("main h1").firstChild.replaceData(0, 7, "Last edit")
            """)
        docs.newDocument()
        for _ in 0..<100 where docs.current?.id == entry.id {
            try await Task.sleep(for: .milliseconds(50))
        }
        let reopened = WorkspaceDocsModel(projectID: "test", store: store)
        #expect(reopened.current?.id != entry.id)
        #expect(reopened.documents.entries.first?.doc.html?.contains("Last edit") == true)
    }
}
