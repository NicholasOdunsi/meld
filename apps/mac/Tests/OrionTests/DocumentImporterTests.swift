import AppKit
import OrionAppCore
import SwiftUI
import Testing
@testable import Orion

struct DocumentImporterTests {
    private func pdf(blank: Bool = false) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        func line(_ text: String, _ y: CGFloat, size: CGFloat = 12) {
            context.textPosition = CGPoint(x: 40, y: y)
            let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font])), context)
        }
        for number in 1...2 {
            context.beginPDFPage(nil)
            if !blank {
                line("Confidential", 770, size: 10)
                if number == 1 {
                    line("Project brief", 680, size: 24)
                    line("First para-", 640)
                    line("graph wraps", 625)
                    line("onto three lines.", 610)
                    line("Another paragraph.", 580)
                    line("• Apples", 550)
                    line("• Pears", 535)
                } else {
                    line("1. Get started", 670)
                    line("2. Finish", 655)
                }
                line("Internal use only", 48, size: 10)
                line("Page \(number) of 2", 28, size: 10)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func expectHeading(_ text: NSAttributedString) throws {
        let font = try #require(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.pointSize > 16)
        #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
    }

    @Test func pdfUsesLayoutAndRemovesRunningMatter() throws {
        let text = try DocumentImporter.convert(pdf(), extension: "pdf")
        #expect(text.string == """
        Project brief
        First paragraph wraps onto three lines.
        Another paragraph.
        • Apples
        • Pears
        1. Get started
        2. Finish
        """)
        try expectHeading(text)
    }

    @Test func markdownSurvivesStorage() throws {
        let source = """
        # Project brief

        A **bold** and *italic* [link](https://example.com).

        - First
        - Second

        1. Ready
        2. Go
        """
        var doc = WorkspaceDoc.empty
        doc.setContent(try DocumentImporter.convert(Data(source.utf8), extension: "md"))
        let text = try JSONDecoder().decode(WorkspaceDoc.self, from: JSONEncoder().encode(doc)).content
        #expect(text.string == "Project brief\nA bold and italic link.\n• First\n• Second\n1. Ready\n2. Go")
        try expectHeading(text)
        for (word, trait) in [("bold", NSFontDescriptor.SymbolicTraits.bold), ("italic", .italic)] {
            let index = (text.string as NSString).range(of: word).location
            let font = try #require(text.attribute(.font, at: index, effectiveRange: nil) as? NSFont)
            #expect(font.fontDescriptor.symbolicTraits.contains(trait))
        }
        let link = (text.string as NSString).range(of: "link").location
        #expect(text.attribute(.link, at: link, effectiveRange: nil) != nil)
    }

    @Test func htmlAndPlainText() throws {
        let source = "<h1>Title</h1><script>ignore</script><p>Hello <b>there</b></p><ol><li>One</li><li>Two</li></ol>"
        let text = try DocumentImporter.convert(Data(source.utf8), extension: "html")
        try expectHeading(text)
        #expect(text.string == "Title\nHello there\n1. One\n2. Two")
        let plain = try DocumentImporter.convert(Data("Literal *text*\r\nNext".utf8), extension: "txt")
        #expect(plain.string == "Literal *text*\nNext")
        let url = try DocumentImporter.convert(Data("https://example.com".utf8), extension: "txt")
        #expect(url.attribute(.link, at: 0, effectiveRange: nil) != nil)
        let table = try DocumentImporter.convert(Data("|A|B|\n|-|-|\n|1|2|".utf8), extension: "md")
        #expect(table.string == "A\tB\n1\t2")
    }

    @Test func docx() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "word")
        try FileManager.default.createDirectory(at: folder.appending(path: "_rels"), withIntermediateDirectories: true)
        let namespace = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        let relationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let document = """
        <w:document xmlns:w="\(namespace)" xmlns:r="\(relationships)"><w:body>
        <w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Heading</w:t></w:r></w:p>
        <w:p><w:hyperlink r:id="link"><w:r><w:t>Paragraph</w:t></w:r></w:hyperlink></w:p>
        <w:p><w:pPr><w:numPr><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>First</w:t></w:r></w:p>
        <w:p><w:pPr><w:numPr><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>Second</w:t></w:r></w:p>
        </w:body></w:document>
        """
        let numbering = """
        <w:numbering xmlns:w="\(namespace)">
        <w:abstractNum w:abstractNumId="0"><w:lvl w:ilvl="0"><w:numFmt w:val="decimal"/></w:lvl></w:abstractNum>
        <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>
        """
        let links = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="link" Type="\(relationships)/hyperlink" Target="https://example.com" TargetMode="External"/>
        </Relationships>
        """
        try Data(document.utf8).write(to: folder.appending(path: "document.xml"))
        try Data(numbering.utf8).write(to: folder.appending(path: "numbering.xml"))
        try Data(links.utf8).write(to: folder.appending(path: "_rels/document.xml.rels"))
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-qr", "sample.docx", "word"]
        try zip.run()
        zip.waitUntilExit()
        let imported = try DocumentImporter.word(root.appending(path: "sample.docx"))
        try expectHeading(imported)
        #expect(imported.string == "Heading\nParagraph\n1. First\n2. Second")
        #expect(imported.attribute(.link, at: 8, effectiveRange: nil) != nil)
    }

    @MainActor @Test func dropCreatesDraftAndKeepsScansAndFailures() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceDocStore(root: root)
        let model = WorkspaceModel(projectID: "test", docStore: store)
        let original = WorkspaceDoc(title: "Existing", body: "Keep me")
        try #require(model.docs.create(original))
        let url = root.appending(path: "Brief.PDF")
        for (data, failed) in [(try pdf(blank: true), false), (Data("broken".utf8), true)] {
            try data.write(to: url)
            model.receive(.file(url))
            #expect(model.droppedFile == nil)
            #expect(model.docs.isImporting)
            #expect(model.docs.current?.doc.title == "Brief")
            while model.docs.isImporting { try await Task.sleep(for: .milliseconds(10)) }
            let saved = store.loadDocuments(projectID: "test")
            #expect(saved.entries.first?.doc == original)
            let draft = try #require(saved.selected?.doc)
            let copy = try #require(draft.originalFile)
            #expect(copy != url)
            #expect(try Data(contentsOf: copy) == data)
            if !failed {
                #expect(draft.body == "This PDF has no selectable text")
            } else {
                #expect(draft.importFailed == true)
            }
        }
    }

    @MainActor @Test func switchingDraftsDuringImportKeepsSelectionAndEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WorkspaceDocStore(root: root)
        let model = WorkspaceModel(projectID: "test", docStore: store)
        try #require(model.docs.create(WorkspaceDoc(title: "Existing", body: "Before")))
        let previous = try #require(model.docs.current)
        let url = root.appending(path: "New.txt")
        try Data("Imported".utf8).write(to: url)
        model.receive(.file(url))
        model.docs.select(previous.id)
        try #require(model.docs.replace(previous, with: WorkspaceDoc(title: "Existing", body: "After")))
        for _ in 0..<100 {
            if model.docs.documents.entries.last?.doc.body == "Imported" { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let saved = store.loadDocuments(projectID: "test")
        #expect(saved.selected?.doc.body == "After")
        #expect(saved.entries.last?.doc.body == "Imported")
        #expect(model.docs.focusRequest == nil)
    }

    @MainActor @Test func importedDraftIsFocusedAndEditable() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "Notes.md")
        try Data("# Heading\n\nBody".utf8).write(to: file)
        let store = WorkspaceDocStore(root: root)
        let model = WorkspaceModel(projectID: "project", docStore: store)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let pane = DocsPane(docs: model.docs, droppedFile: .constant(nil), droppedText: .constant(nil))
        let host = NSHostingView(rootView: pane)
        window.contentView = host
        model.receive(.file(file))
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if model.docs.current?.doc.body == "Heading\nBody", model.docs.focusRequest == nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let editor = try #require(window.firstResponder as? NSTextView)
        #expect(editor.selectedRange().location == editor.string.utf16.count)
        #expect(editor.frame.width > 100)
        editor.insertText(" edited", replacementRange: editor.selectedRange())
        let saved = store.load(projectID: "project")
        #expect(saved.body == "Heading\nBody edited")
        try expectHeading(saved.content)
    }
}
