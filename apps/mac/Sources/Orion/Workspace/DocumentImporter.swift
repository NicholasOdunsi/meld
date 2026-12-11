import AppKit
import OrionAppCore

extension WorkspaceDoc {
    mutating func setContent(_ text: NSAttributedString) {
        body = text.string
        richText = body.isEmpty ? nil : text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:])
    }

    var content: NSAttributedString {
        if let richText, let text = NSAttributedString(rtf: richText, documentAttributes: nil) {
            return text
        }
        return DocumentImporter.styled(body)
    }
}

enum DocumentImporter {
    static func supports(_ url: URL) -> Bool {
        ["pdf", "docx", "md", "markdown", "txt", "html", "htm"].contains(url.pathExtension.lowercased())
    }

    static func read(_ draft: WorkspaceDoc, from url: URL, into directory: URL) -> WorkspaceDoc {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var result = draft
        do {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let copy = directory.appending(path: url.lastPathComponent)
            try FileManager.default.copyItem(at: url, to: copy)
            result.originalFile = copy
            let ext = url.pathExtension.lowercased()
            let content = try ext == "docx" ? word(copy) : convert(Data(contentsOf: copy), extension: ext)
            result.setContent(content)
        } catch {
            result.importFailed = true
        }
        return result
    }

    static func convert(_ data: Data, extension ext: String) throws -> NSAttributedString {
        if ext == "pdf" { return try pdf(data) }
        let encoding: String.Encoding = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) ? .utf16 : .utf8
        guard let source = String(data: data, encoding: encoding) ?? String(data: data, encoding: .windowsCP1252),
              !source.contains("\0") else { throw CocoaError(.fileReadCorruptFile) }
        switch ext {
        case "md", "markdown": return try markdown(source)
        case "html", "htm": return try html(source)
        default:
            let text = NSMutableAttributedString(attributedString: styled(source.replacingOccurrences(of: "\r\n", with: "\n")))
            addLinks(to: text)
            return text
        }
    }

    static func addLinks(to text: NSMutableAttributedString) {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return }
        let all = NSRange(location: 0, length: text.length)
        for match in detector.matches(in: text.string, range: all) {
            if let url = match.url, ["https", "http", "mailto"].contains(url.scheme?.lowercased()),
               text.attribute(.link, at: match.range.location, effectiveRange: nil) == nil {
                text.addAttribute(.link, value: url, range: match.range)
            }
        }
    }

    static func styled(_ string: String, heading: Int = 0, bold: Bool = false,
                       italic: Bool = false, link: URL? = nil) -> NSAttributedString {
        let size: CGFloat = heading == 0 ? 15 : heading == 1 ? 26 : heading == 2 ? 21 : 18
        var font = NSFont.systemFont(ofSize: size, weight: bold || heading > 0 ? .bold : .regular)
        if italic, let slanted = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(
            font.fontDescriptor.symbolicTraits.union(.italic)), size: size) {
            font = slanted
        }
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let link, ["https", "http", "mailto"].contains(link.scheme?.lowercased()) {
            attributes[.link] = link
        }
        if heading > 0 {
            let style = NSMutableParagraphStyle()
            style.headerLevel = heading
            attributes[.paragraphStyle] = style
        }
        return NSAttributedString(string: string, attributes: attributes)
    }

    private static func markdown(_ source: String) throws -> NSAttributedString {
        let document = try AttributedString(markdown: source)
        let output = NSMutableAttributedString()
        var previous: Int?
        for run in document.runs {
            let components = run.presentationIntent?.components ?? []
            var heading = 0
            var ordinal: Int?
            var marker = ""
            var separator = "\n"
            for component in components {
                switch component.kind {
                case .header(let level): heading = level
                case .listItem(let number): ordinal = number
                case .orderedList where marker.isEmpty: marker = "\(ordinal ?? 1). "
                case .unorderedList where marker.isEmpty: marker = "• "
                case .tableCell(let column) where column > 0: separator = "\t"
                default: break
                }
            }
            if let id = components.first?.identity, id != previous {
                if output.length > 0 { output.append(styled(separator)) }
                output.append(styled(marker))
                previous = id
            }
            let intent = run.inlinePresentationIntent ?? []
            output.append(styled(String(document[run.range].characters), heading: heading,
                                 bold: intent.contains(.stronglyEmphasized),
                                 italic: intent.contains(.emphasized), link: run.link))
        }
        return output
    }

    // Walk only document text. WebKit's HTML importer can load external resources.
    private static func html(_ source: String) throws -> NSAttributedString {
        let document = try XMLDocument(xmlString: source, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        let output = NSMutableAttributedString()
        var lists: [Int] = []
        var newline = false
        func visit(_ node: XMLNode, heading: Int = 0, bold: Bool = false, italic: Bool = false, link: URL? = nil) {
            func append(_ value: String) {
                guard !value.isEmpty else { return }
                if newline, output.length > 0 {
                    if output.string.hasSuffix(" ") {
                        output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1))
                    }
                    output.append(styled("\n"))
                }
                newline = false
                output.append(styled(value, heading: heading, bold: bold, italic: italic, link: link))
            }
            if node.kind == .text {
                let value = (node.stringValue ?? "").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                if value != " " || !newline { append(value) }
                return
            }
            guard let element = node as? XMLElement, let name = element.localName?.lowercased(),
                  !["head", "script", "style", "iframe", "noscript", "template", "svg"].contains(name) else { return }
            let level = ["h1", "h2", "h3", "h4", "h5", "h6"].firstIndex(of: name).map { $0 + 1 }
            let block = level != nil || ["p", "div", "section", "article", "br", "tr", "blockquote", "li"].contains(name)
            if block { newline = true }
            if name == "ul" || name == "ol" { lists.append(name == "ul" ? 0 : 1) }
            if name == "li" {
                if let index = lists.indices.last, lists[index] > 0 {
                    append("\(lists[index]). ")
                    lists[index] += 1
                } else { append("• ") }
            }
            let href = element.attribute(forName: "href")?.stringValue.flatMap(URL.init(string:))
            for child in element.children ?? [] {
                visit(child, heading: level ?? heading, bold: bold || ["b", "strong", "th"].contains(name),
                      italic: italic || ["i", "em"].contains(name), link: name == "a" ? href : link)
            }
            if name == "td" || name == "th" { append("\t") }
            if name == "ul" || name == "ol" { lists.removeLast() }
            if block { newline = true }
        }
        if let root = document.rootElement() { visit(root) }
        if output.string.hasSuffix(" ") { output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1)) }
        return output
    }
}
