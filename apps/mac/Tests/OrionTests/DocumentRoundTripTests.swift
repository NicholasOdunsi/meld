import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct DocumentRoundTripTests {
    @Test func legacyDraftRetainsFormattingAcrossSelectionAndSave() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceDocStore(root: root)
        let text = NSAttributedString(string: "Original notes", attributes: [
            .font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize),
            .link: try #require(URL(string: "https://example.com/notes"))
        ])
        var old = WorkspaceDoc(title: "Draft", body: text.string)
        old.richText = try #require(text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:]))
        var drafts = WorkspaceDocuments()
        let first = drafts.append(old)
        drafts.append(WorkspaceDoc(title: "Other", body: "Newer notes"))
        try store.saveDocuments(drafts, projectID: "legacy")

        let docs = WorkspaceDocsModel(projectID: "legacy", store: store)
        docs.select(first.id)
        let reopened = WorkspaceDocsModel(projectID: "legacy", store: store)
        let doc = try #require(reopened.current?.doc)
        #expect(doc.html?.contains("<strong>Original notes</strong>") == true)
        #expect(doc.html?.contains("https://example.com/notes") == true)
        #expect(doc.richText == nil)
        #expect(doc.body == old.body)
    }

    @Test func tableCellsRemainSeparateAndEditable() {
        let table = NSTextTable()
        table.numberOfColumns = 2
        let text = NSMutableAttributedString()
        for (index, name) in ["Owner", "Status", "Taylor", "Ready"].enumerated() {
            let style = NSMutableParagraphStyle()
            style.textBlocks = [NSTextTableBlock(table: table, startingRow: index / 2, rowSpan: 1,
                                                 startingColumn: index % 2, columnSpan: 1)]
            text.append(NSAttributedString(string: name + "\n", attributes: [.paragraphStyle: style]))
        }
        let html = RichFileImport.render(text)
        #expect(html.components(separatedBy: "<td ").count == 5)
        #expect(html.components(separatedBy: "<tr>").count == 3)
        #expect(html.contains("Status</p></td></tr><tr>"))
        #expect(html.hasSuffix("</td></tr></tbody></table>"))
    }

    @Test func formattedDraftSurvivesSaveAndReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = WorkspaceDocStore(root: root)
        let model = WorkspaceModel(projectID: "roundtrip", docStore: store)
        let text = NSAttributedString(string: "Project scope", attributes: [
            .font: try #require(NSFont(name: "Helvetica-Bold", size: 24)),
            .foregroundColor: NSColor.red,
        ])
        for (ext, type) in [("docx", NSAttributedString.DocumentType.officeOpenXML),
                            ("rtf", .rtf), ("odt", .openDocument), ("doc", .docFormat)] {
            let file = root.appending(path: "Plan.\(ext)")
            let data = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: type])
            try data.write(to: file)
            model.receive(.file(file))
            await model.documentImport?.value
            try #require(model.droppedFile == nil, "Expected editable \(ext)")
            let draft = try #require(model.docs.current)
            let markup = try #require(draft.doc.html)
            #expect(markup.contains("<strong>"), "Missing bold in \(ext): \(markup)")
            #expect(markup.contains("Project scope"))
            #expect(markup.contains("color:"), "Missing color in \(ext): \(markup)")
            var edited = draft.doc
            edited.title = "Updated \(ext)"
            #expect(model.docs.replace(draft, with: edited))
            #expect(store.load(projectID: "roundtrip") == edited)
            #expect(try Data(contentsOf: file) == data)
        }
        #expect(model.docs.documents.entries.count == 4)
    }
}
