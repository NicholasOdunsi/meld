import AppKit
import OrionAppCore
import UniformTypeIdentifiers

enum RichFileImport {
    private static let formats: [String: NSAttributedString.DocumentType] = [
        "docx": .officeOpenXML, "doc": .docFormat, "rtf": .rtf, "rtfd": .rtfd, "odt": .openDocument
    ]

    static func supports(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return formats[ext] != nil || ["txt", "text", "html", "htm"].contains(ext)
    }

    @concurrent
    static func extract(from url: URL) async -> WorkspaceDoc? {
        guard url.isFileURL, supports(url), !Task.isCancelled else { return nil }
        let ext = url.pathExtension.lowercased()
        let title = url.deletingPathExtension().lastPathComponent
        if let type = formats[ext] {
            guard let text = try? NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil),
                  text.length > 0 else { return nil }
            let html = render(text)
            guard !Task.isCancelled else { return nil }
            return WorkspaceDoc(title: title, body: text.string, html: html)
        }
        guard let source = readText(url) else { return nil }
        if ["htm", "html"].contains(ext) {
            // Only the editor parses markup. Its inert template and sanitizer run before insertion.
            let body = source.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            return WorkspaceDoc(title: title, body: body, html: source)
        }
        let links = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let html = source.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: .newlines)
            .map { "<p>\(linkedText($0, detector: links))</p>" }.joined()
        return WorkspaceDoc(title: title, body: source, html: html)
    }

    static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        guard let text = String(data: data, encoding: utf16 ? .utf16 : .utf8)
            ?? String(data: data, encoding: .windowsCP1252), !text.contains("\0") else { return nil }
        return text
    }

    private static func linkedText(_ text: String, detector: NSDataDetector?) -> String {
        let source = text as NSString
        var html = ""
        var start = 0
        let range = NSRange(location: 0, length: source.length)
        for match in detector?.matches(in: text, range: range) ?? [] {
            guard let url = match.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased()) else { continue }
            html += escape(source.substring(with: NSRange(location: start, length: match.range.location - start)))
            html += "<a href=\"\(escape(url.absoluteString))\">\(escape(source.substring(with: match.range)))</a>"
            start = NSMaxRange(match.range)
        }
        return html + escape(source.substring(from: start))
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func render(_ text: NSAttributedString) -> String {
        let source = text.string as NSString
        var start = 0, list: String?, result = ""
        var cell: NSTextTableBlock?
        while start < source.length && !Task.isCancelled {
            var end = 0, next = 0
            source.getParagraphStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: start, length: 0))
            let attrs = text.attributes(at: start, effectiveRange: nil)
            let para = attrs[.paragraphStyle] as? NSParagraphStyle
            let font = attrs[.font] as? NSFont
            let size = font?.pointSize ?? 12
            let heading = para?.headerLevel ?? 0
            let level = heading > 0 ? min(6, heading) : size >= 24 ? 1 : size >= 18 ? 2 : 0
            let tag = level == 0 ? "p" : "h\(level)"
            let align = para?.alignment == .center ? "center" : para?.alignment == .right ? "right" : ""
            let current = para?.textLists.last.map { $0.markerFormat == .decimal ? "ol" : "ul" }
            // AppKit models each cell as a block on one or more paragraphs.
            // Close inner lists before their containing cell, row and table.
            let nextCell = para?.textBlocks.last as? NSTextTableBlock
            let newTable = cell?.table !== nextCell?.table
            let newRow = newTable || cell?.startingRow != nextCell?.startingRow
            let newCell = newRow || cell?.startingColumn != nextCell?.startingColumn
            if newCell || current != list, let list { result += "</\(list)>" }
            if newCell, cell != nil {
                result += "</td>"
                if newRow { result += "</tr>" }
                if newTable { result += "</tbody></table>" }
            }
            if newCell, let nextCell {
                if newTable { result += "<table><tbody>" }
                if newRow { result += "<tr>" }
                result += "<td colspan=\"\(nextCell.columnSpan)\" rowspan=\"\(nextCell.rowSpan)\">"
            }
            cell = nextCell
            if newCell || current != list, let current { result += "<\(current)>" }
            list = current
            if current != nil {
                result += "<li>"
                let marker = source.range(of: #"^\t[^\t]+\t"#, options: .regularExpression, range: NSRange(location: start, length: end - start))
                if marker.location == start { start += marker.length }
            }
            result += align.isEmpty ? "<\(tag)>" : "<\(tag) style=\"text-align: \(align)\">"
            text.enumerateAttributes(in: NSRange(location: start, length: end - start)) { attributes, range, _ in
                if let attachment = attributes[.attachment] as? NSTextAttachment,
                   let data = attachment.fileWrapper.flatMap({ $0.isRegularFile ? $0.regularFileContents : nil }) ?? attachment.contents,
                   let image = CGImageSourceCreateWithData(data as CFData, nil),
                   let identifier = CGImageSourceGetType(image),
                   let type = UTType(identifier as String),
                   [.png, .jpeg, .gif, .webP].contains(type), let mime = type.preferredMIMEType {
                    result += "<img src=\"data:\(mime);base64,\(data.base64EncodedString())\">"
                    return
                }
                let font = attributes[.font] as? NSFont
                let traits = font?.fontDescriptor.symbolicTraits ?? []
                var run = escape(source.substring(with: range))
                if traits.contains(.bold) { run = "<strong>\(run)</strong>" }
                if traits.contains(.italic) { run = "<em>\(run)</em>" }
                if (attributes[.underlineStyle] as? Int ?? 0) != 0 { run = "<u>\(run)</u>" }
                if (attributes[.strikethroughStyle] as? Int ?? 0) != 0 { run = "<s>\(run)</s>" }
                if let rgb = (attributes[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB) {
                    let values = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
                    if values.allSatisfy(\.isFinite), values.contains(where: { $0 > 0.01 }) {
                        let hex = values.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
                        run = "<span style=\"color: #\(hex)\">\(run)</span>"
                    }
                }
                if let link = attributes[.link] { run = "<a href=\"\(escape(String(describing: link)))\">\(run)</a>" }
                result += run
            }
            result += "</\(tag)>"
            if current != nil { result += "</li>" }
            start = next
        }
        if let list { result += "</\(list)>" }
        if cell != nil { result += "</td></tr></tbody></table>" }
        return result
    }
}
