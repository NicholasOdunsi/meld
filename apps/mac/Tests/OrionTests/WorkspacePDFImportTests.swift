import AppKit
import CoreText
import OrionAppCore
import PDFKit
import Testing
@testable import Orion

@MainActor
struct WorkspacePDFImportTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func makePDF(_ draw: (CGContext) throws -> Void) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "Field report.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 480, height: 320)
        let writer = CGContext(url as CFURL, mediaBox: &bounds, nil)
        let context = try #require(writer)
        defer { context.closePDF() }
        try draw(context)
        return url
    }

    private func line(_ text: String, in context: CGContext, y: CGFloat,
                      font: String = "Helvetica", size: CGFloat = 14, color: CGColor = .black) {
        let value = NSAttributedString(string: text, attributes: [
            .font: CTFontCreateWithName(font as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        context.textPosition = CGPoint(x: 32, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(value), context)
    }

    @Test func removesRunningMatterAndKeepsListItemsSeparate() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try makePDF { context in
            for number in 1...2 {
                context.beginPDFPage(nil)
                line("Confidential", in: context, y: 300)
                line("A para-", in: context, y: 210)
                line("graph", in: context, y: 192)
                line("1. Review", in: context, y: 174)
                line("2. Publish", in: context, y: 156)
                line("Page \(number) of 2", in: context, y: 10)
                context.endPDFPage()
            }
        }
        let doc = try #require(await WorkspacePDFImport.extract(from: url))
        let html = try #require(doc.html)
        #expect(!html.contains("Confidential"))
        #expect(!html.contains("Page "))
        #expect(html.contains("A paragraph</p><p>1. Review</p><p>2. Publish"))
    }

    @Test func preservesTextLayerWhileReflowingStyledLines() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try makePDF { context in
            context.beginPDFPage(nil)
            line("Field notes", in: context, y: 260, font: "Helvetica-Bold", size: 30)
            line("A <sample> & more", in: context, y: 212)
            line("on another line", in: context, y: 195)
            line("Important", in: context, y: 150, font: "Helvetica-Oblique",
                 color: CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            context.endPDFPage()
        }
        let page = try #require(PDFDocument(url: url)?.page(at: 0))
        let result = await WorkspacePDFImport.extract(from: url)
        let doc = try #require(result)
        #expect(doc.title == "Field report")
        #expect(doc.body == page.string?.trimmingCharacters(in: .whitespacesAndNewlines))
        let html = try #require(doc.html)
        #expect(html.contains("<h1>"))
        #expect(html.contains("<strong>"))
        #expect(html.contains("<em>"))
        #expect(html.contains("&lt;sample&gt; &amp; more on another line</p>"))
        #expect(!html.contains("<sample>"))
        // Some PDFKit versions omit foreground color in the recovered text layer.
        if let value = page.attributedString {
            let index = (value.string as NSString).range(of: "Important").location
            if index != NSNotFound, let color = value.attribute(.foregroundColor, at: index,
                                                               effectiveRange: nil) as? NSColor,
               color.usingColorSpace(.sRGB)?.redComponent == 1 {
                #expect(html.contains("color: #FF0000"))
            }
        }
    }

    @Test func recognizesImageOnlyPageBetweenNativePages() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try makePDF { context in
            let bitmap = try #require(CGContext(data: nil, width: 960, height: 640, bitsPerComponent: 8,
                                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            bitmap.setFillColor(gray: 1, alpha: 1)
            bitmap.fill(CGRect(x: 0, y: 0, width: 960, height: 640))
            line("Mountain Valley", in: bitmap, y: 310, size: 80)
            let scan = try #require(bitmap.makeImage())
            context.beginPDFPage(nil)
            line("First page", in: context, y: 200)
            context.endPDFPage()
            context.beginPDFPage(nil)
            context.draw(scan, in: CGRect(x: 0, y: 0, width: 480, height: 320))
            context.endPDFPage()
            context.beginPDFPage(nil)
            line("Last page", in: context, y: 200)
            context.endPDFPage()
        }
        let result = await WorkspacePDFImport.extract(from: url)
        let doc = try #require(result)
        #expect(doc.body.hasPrefix("First page\n\n"))
        #expect(doc.body.localizedCaseInsensitiveContains("Mountain"))
        #expect(doc.body.hasSuffix("\n\nLast page"))
    }

    @Test func cancelledImportNeverReturnsAPartialDraft() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try makePDF { context in
            context.beginPDFPage(nil)
            line("Do not import", in: context, y: 200)
            context.endPDFPage()
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await WorkspacePDFImport.extract(from: url)
        }
        let result = await task.value
        #expect(result == nil)
    }
}
