import AppKit
import CoreText
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct WorkspaceDocumentImportTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func makePDF(_ pages: [String]) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "Project brief.PDF")
        var bounds = CGRect(x: 0, y: 0, width: 400, height: 400)
        let writer = CGContext(url as CFURL, mediaBox: &bounds, nil)
        let context = try #require(writer)
        for page in pages {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
            if !page.isEmpty {
                let text = NSAttributedString(string: page, attributes: [.font: NSFont.systemFont(ofSize: 14)])
                context.textPosition = CGPoint(x: 40, y: 200)
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    @Test func markdownDropOpensEditableCopyAndPreservesSource() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "HERMORD-Brand-System.md")
        let source = "# Brand system\n\n**Core line**  \nSecond line\n"
        try source.write(to: url, atomically: true, encoding: .utf8)
        let store = WorkspaceDocStore(root: root)
        let model = WorkspaceModel(projectID: "project", docStore: store)
        model.receive(.file(url))
        await model.documentImport?.value
        #expect(model.droppedFile == nil)
        let entry = try #require(model.docs.current)
        #expect(entry.doc.title == "HERMORD-Brand-System")
        #expect(entry.doc.body == source)
        let copy = try #require(entry.doc.originalFile)
        #expect(copy != url)
        #expect(try String(contentsOf: copy, encoding: .utf8) == source)
        var revised = entry.doc
        revised.body += "New paragraph"
        #expect(model.docs.replace(entry, with: revised))
        #expect(store.load(projectID: "project") == revised)
        #expect(try String(contentsOf: url, encoding: .utf8) == source)
    }

    @Test func importsPagesIntoSeparateEditableDraft() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try makePDF(["First page", "", "Last page"])
        let original = try Data(contentsOf: url)
        let store = WorkspaceDocStore(root: root)
        let model = WorkspaceModel(projectID: "project", docStore: store)
        let previous = WorkspaceDoc(title: "Notes", body: "Keep this")
        model.docs.create(previous)
        model.droppedText = "Old preview"
        model.receive(.file(url))
        await model.documentImport?.value

        #expect(model.panes.tools == [.docs])
        #expect(model.droppedFile == nil)
        #expect(model.droppedText == nil)
        let imported = try #require(model.docs.current)
        #expect(imported.doc.title == "Project brief")
        #expect(imported.doc.body == "First page\n\nLast page")
        var edited = imported.doc
        edited.body = "Revised"
        #expect(model.docs.replace(imported, with: edited))
        let saved = store.loadDocuments(projectID: "project")
        #expect(saved.entries.map(\.doc) == [previous, edited])
        #expect(saved.selected?.doc == edited)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test func noTextOrInvalidPDFCreatesEditableDraftAndKeepsExistingDraft() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try makePDF([""])
        let model = WorkspaceModel(projectID: "project", docStore: WorkspaceDocStore(root: root))
        model.docs.create(WorkspaceDoc(title: "Notes", body: "Keep this"))
        let before = model.docs.documents
        let invalid = root.appending(path: "empty.pdf")
        try Data().write(to: invalid)
        for file in [url, invalid] {
            model.receive(.file(file))
            await model.documentImport?.value
            #expect(model.droppedFile == nil)
            #expect(model.focused == .docs)
            #expect(model.takeWalyQuestion() == nil)
            let entry = try #require(model.docs.current)
            #expect(entry.doc.importFailed == true)
            #expect(model.docs.replace(entry, with: entry.doc.updatingContent(body: "Typed", html: "<p>Typed</p>")))
            #expect(model.docs.documents.entries.first == before.selected)
        }
    }

    @Test func filePickerImportReusesBlankPadAndReportsSaveFailure() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try makePDF(["A new draft"])
        let model = WorkspaceModel(projectID: "project", docStore: WorkspaceDocStore(root: root))
        model.importFile(url)
        await model.documentImport?.value
        #expect(model.docs.documents.entries.count == 1)
        #expect(model.docs.current?.doc.body == "A new draft")
        #expect(model.droppedFile == nil)

        // A regular file cannot serve as the draft store directory.
        let blocked = WorkspaceModel(projectID: "project", docStore: WorkspaceDocStore(root: url))
        blocked.importFile(url)
        await blocked.documentImport?.value
        #expect(blocked.docs.saveError != nil)
        #expect(blocked.docs.current?.doc == .empty)
        #expect(blocked.droppedFile == url)
        #expect(blocked.documentImportMessage != nil)
    }

    @Test func newerDropSupersedesPendingExtraction() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try makePDF(["First page"])
        let model = WorkspaceModel(projectID: "project", docStore: WorkspaceDocStore(root: root))
        model.receive(.file(url))
        let pending = try #require(model.documentImport)
        model.receive(.text("New preview"))
        await pending.value
        #expect(model.droppedText == nil)
        #expect(model.documentImportMessage == nil)
        #expect(model.docs.current?.doc.body == "New preview")
    }
}

extension WorkspaceDocumentImportTests {
    @Test func dropKeepsExplicitBlankAndReopensSelectedDocument() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceDocStore(root: root)
        let model = WorkspaceModel(projectID: "test", docStore: store)
        model.docs.newDocument()
        let blank = try #require(model.docs.current)
        let file = root.appending(path: "Mockup.bin")
        try Data([1, 2, 3]).write(to: file)
        model.receive(.file(file))
        await model.documentImport?.value
        let imported = try #require(model.docs.current)
        #expect(imported.id != blank.id)
        #expect(imported.doc.originalFile?.lastPathComponent == "Mockup.bin")
        #expect(model.docs.documents.entries.contains(blank))
        model.docs.select(blank.id)
        model.docs.rename(blank.id, to: "Notes")
        model.docs.delete(imported.id)
        let reopened = WorkspaceModel(projectID: "test", docStore: store)
        #expect(reopened.docs.current?.id == blank.id)
        #expect(reopened.docs.current?.title == "Notes")
        #expect(!reopened.docs.documents.entries.contains(imported))
    }
}
