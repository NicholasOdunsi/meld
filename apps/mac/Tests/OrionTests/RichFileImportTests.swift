import AppKit
import OrionAppCore
import Testing
@testable import Orion

@MainActor
struct RichFileImportTests {
    @Test func supportsWordRTFOpenDocumentTextAndHTML() {
        for ext in ["docx", "DOC", "rtf", "rtfd", "odt", "txt", "text", "HTML", "htm"] {
            #expect(RichFileImport.supports(URL(fileURLWithPath: "/tmp/Brief.\(ext)")))
        }
        for name in ["/tmp/Brief.pdf", "/tmp/Brief.md", "/tmp/Brief.markdown", "/tmp/Brief.png", "/tmp/Brief"] {
            #expect(RichFileImport.supports(URL(fileURLWithPath: name)) == false)
        }
    }

    @Test func plainTextBecomesEscapedParagraphs() async throws {
        let source = "Tom & Jerry\n<draft> \"v1\"\n\nNext"
        let html = "<p>Tom &amp; Jerry</p><p>&lt;draft&gt; &quot;v1&quot;</p><p></p><p>Next</p>"
        for ext in ["txt", "text"] {
            let url = try scratch("Note.\(ext)")
            defer { finish(url) }
            try source.write(to: url, atomically: true, encoding: .utf8)
            let doc = try #require(await RichFileImport.extract(from: url))
            #expect(doc == WorkspaceDoc(title: "Note", body: source, html: html))
        }
    }

    @Test func legacyTextKeepsAccentsAndLinks() async throws {
        let url = try scratch("Note.txt")
        defer { finish(url) }
        let source = "Café https://example.com/notes"
        for encoding in [String.Encoding.utf16, .windowsCP1252] {
            try source.write(to: url, atomically: true, encoding: encoding)
            let doc = try #require(await RichFileImport.extract(from: url))
            #expect(doc.body == source)
            #expect(doc.html?.contains("<a href=\"https://example.com/notes\">") == true)
        }
    }

    @Test func htmlKeepsSourceAndFlattensTagsIntoBody() async throws {
        let source = "<h1>Title</h1><p>Hello <strong>bold</strong></p><script>alert(1)</script>"
        let body = " Title  Hello  bold   alert(1) "
        for ext in ["html", "htm"] {
            let url = try scratch("Page.\(ext)")
            defer { finish(url) }
            try source.write(to: url, atomically: true, encoding: .utf8)
            let doc = try #require(await RichFileImport.extract(from: url))
            #expect(doc == WorkspaceDoc(title: "Page", body: body, html: source))
        }
    }

    @Test func skipsNonFilesUnsupportedAndCorruptContainers() async throws {
        let remote = try #require(URL(string: "https://example.com/notes.docx"))
        #expect(RichFileImport.supports(remote))
        #expect(await RichFileImport.extract(from: remote) == nil)

        let missing = FileManager.default.temporaryDirectory.appending(path: "missing-\(UUID().uuidString).txt")
        #expect(await RichFileImport.extract(from: missing) == nil)

        for (name, contents) in [("Notes.md", "# Hi\n"), ("Notes.pdf", "%PDF")] {
            let url = try scratch(name)
            defer { finish(url) }
            try contents.write(to: url, atomically: true, encoding: .utf8)
            #expect(await RichFileImport.extract(from: url) == nil)
        }

        let broken = try scratch("broken.docx")
        defer { finish(broken) }
        try Data([0x00, 0x01, 0x02, 0x03]).write(to: broken)
        #expect(await RichFileImport.extract(from: broken) == nil)
    }

    @Test func richTextKeepsHeadingsMarksColorAlignmentListsAndLinks() async throws {
        let url = try scratch("Memo.RTF")
        defer { finish(url) }
        try formattedRTF().write(to: url)

        let doc = try #require(await RichFileImport.extract(from: url))
        let html = try #require(doc.html)
        #expect(doc.title == "Memo")
        #expect(doc.body.contains("Title"))
        #expect(doc.body.contains("Plain"))
        #expect(html.contains("<h1>"))
        #expect(html.contains("Title"))
        #expect(html.contains("<strong>bold</strong>"))
        #expect(html.contains("<em>italic</em>"))
        #expect(html.contains("<u>under</u>"))
        #expect(html.contains("<s>struck</s>"))
        #expect(html.contains("<span style=\"color: #FF0000\">red</span>"))
        #expect(html.contains("#000000") == false)
        #expect(html.contains("<p style=\"text-align: center\">Centered</p>"))
        #expect(html.contains("<p style=\"text-align: right\">Righted</p>"))
        #expect(html.contains("<ul>"))
        #expect(html.contains("<li>"))
        #expect(html.contains("Alpha"))
        #expect(html.contains("Beta"))
        #expect(html.contains("<ol>"))
        #expect(html.contains("First"))
        #expect(html.contains("<a href=\"https://example.com/docs\">docs</a>"))
    }

    @Test func readsDocDocxOdtAndRtfd() async throws {
        let phrase = "Editable draft"
        let text = NSAttributedString(string: phrase, attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let range = NSRange(location: 0, length: text.length)
        let cases: [(String, NSAttributedString.DocumentType, Bool)] = [
            ("Project brief.docx", .officeOpenXML, false),
            ("Project brief.doc", .docFormat, false),
            ("Project brief.odt", .openDocument, false),
            ("Project brief.rtfd", .rtfd, true)
        ]
        for (name, type, package) in cases {
            let url = try scratch(name)
            defer { finish(url) }
            if package {
                let wrapper = try text.fileWrapper(from: range, documentAttributes: [.documentType: type])
                try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
            } else {
                let data = try text.data(from: range, documentAttributes: [.documentType: type])
                try data.write(to: url)
            }
            let doc = try #require(await RichFileImport.extract(from: url))
            #expect(doc.title == "Project brief")
            #expect(doc.body.contains(phrase))
            #expect(doc.html?.contains(phrase) == true)
            #expect(doc.html?.contains("<p>") == true)
        }
    }

    private func scratch(_ name: String) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "rich-import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appending(path: name)
    }

    private func finish(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private func formattedRTF() throws -> Data {
        let bodyFont = try #require(NSFont(name: "Helvetica", size: 13))
        let italic = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
        let text = NSMutableAttributedString()

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.headerLevel = 1
        text.append(NSAttributedString(string: "Title\n", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 28),
            .paragraphStyle: titleStyle
        ]))

        let bodyStyle = NSMutableParagraphStyle()
        func append(_ string: String, _ attributes: [NSAttributedString.Key: Any] = [:]) {
            var attrs = attributes
            attrs[.paragraphStyle] = bodyStyle
            if attrs[.font] == nil { attrs[.font] = bodyFont }
            text.append(NSAttributedString(string: string, attributes: attrs))
        }
        append("Plain ")
        append("bold", [.font: NSFontManager.shared.convert(bodyFont, toHaveTrait: .boldFontMask)])
        append(" ")
        append("italic", [.font: italic])
        append(" ")
        append("under", [.underlineStyle: NSUnderlineStyle.single.rawValue])
        append(" ")
        append("struck", [.strikethroughStyle: NSUnderlineStyle.single.rawValue])
        append(" ")
        append("red", [.foregroundColor: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)])
        append(" ")
        append("docs", [.link: try #require(URL(string: "https://example.com/docs"))])
        append("\n")

        let center = NSMutableParagraphStyle()
        center.alignment = .center
        text.append(NSAttributedString(string: "Centered\n", attributes: [
            .font: bodyFont,
            .paragraphStyle: center
        ]))
        let right = NSMutableParagraphStyle()
        right.alignment = .right
        text.append(NSAttributedString(string: "Righted\n", attributes: [
            .font: bodyFont,
            .paragraphStyle: right
        ]))

        let bullets = NSMutableParagraphStyle()
        bullets.textLists = [NSTextList(markerFormat: .disc, options: [], startingItemNumber: 1)]
        text.append(NSAttributedString(string: "\t•\tAlpha\n", attributes: [.font: bodyFont, .paragraphStyle: bullets]))
        text.append(NSAttributedString(string: "\t•\tBeta\n", attributes: [.font: bodyFont, .paragraphStyle: bullets]))
        let numbers = NSMutableParagraphStyle()
        numbers.textLists = [NSTextList(markerFormat: .decimal, options: [], startingItemNumber: 1)]
        text.append(NSAttributedString(string: "\t1.\tFirst\n", attributes: [.font: bodyFont, .paragraphStyle: numbers]))

        let range = NSRange(location: 0, length: text.length)
        return try text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }
}
