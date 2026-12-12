import AppKit
import OrionAppCore
import PDFKit
import Vision

enum WorkspacePDFImport {
    private struct Page {
        let body: String
        let html: String
        let rich: Bool
    }

    private struct Line {
        let text: String
        let html: String
        let size: CGFloat
        let bounds: CGRect
        var bold = false
        var breakBefore = false
    }

    @concurrent
    static func extract(from url: URL) async -> WorkspaceDoc? {
        guard !Task.isCancelled, let pdf = PDFDocument(url: url),
              !pdf.isLocked, pdf.allowsCopying else { return nil }

        let runningText = repeatedMargins(in: pdf)
        var pages: [Page] = []
        for index in 0..<pdf.pageCount {
            guard !Task.isCancelled else { return nil }
            guard let page = pdf.page(at: index) else { continue }
            if let native = autoreleasepool(invoking: { readText(page, excluding: runningText) }) {
                pages.append(native)
            } else if !Task.isCancelled, let image = autoreleasepool(invoking: { rasterize(page) }),
                      let scan = await recognize(image) {
                pages.append(scan)
            }
        }
        guard !Task.isCancelled, !pages.isEmpty else { return nil }
        let body = pages.map(\.body).joined(separator: "\n\n")
        // Without HTML the editor parses Markdown. Only omit it for simple plain text.
        let needsHTML = pages.contains(where: \.rich)
            || body.rangeOfCharacter(from: CharacterSet(charactersIn: "<>&*_~`[]#!+-=|\\")) != nil
            || body.contains(/^\d+[.)]\s/.anchorsMatchLineEndings())
        let html = needsHTML ? pages.map(\.html).joined() : nil
        guard !Task.isCancelled else { return nil }
        return WorkspaceDoc(title: url.deletingPathExtension().lastPathComponent, body: body, html: html)
    }

    private static func repeatedMargins(in pdf: PDFDocument) -> Set<String> {
        guard pdf.pageCount > 1 else { return [] }
        var seen = Set<String>()
        var repeated = Set<String>()
        for index in 0..<pdf.pageCount {
            guard !Task.isCancelled, let page = pdf.page(at: index) else { break }
            let box = page.bounds(for: .cropBox)
            var labels = Set<String>()
            for edge in [CGRectEdge.minYEdge, .maxYEdge] {
                let band = box.divided(atDistance: box.height / 10, from: edge).slice
                for line in page.selection(for: band)?.selectionsByLine() ?? [] {
                    if let text = line.string?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        labels.insert(text)
                    }
                }
            }
            repeated.formUnion(seen.intersection(labels))
            seen.formUnion(labels)
        }
        return repeated
    }

    private static func readText(_ page: PDFPage, excluding runningText: Set<String>) -> Page? {
        guard let source = page.string else { return nil }
        let body = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !Task.isCancelled else { return nil }

        // Keep the original text layer even when PDFKit cannot map its styles to UTF-16 ranges.
        guard let attributed = page.attributedString, attributed.string.utf16.elementsEqual(source.utf16) else {
            let html = escape(body).components(separatedBy: .newlines).joined(separator: "<br>")
            return Page(body: body, html: "<p>\(html)</p>", rich: body.contains(where: \.isNewline))
        }

        let string = source as NSString
        let hasGeometry = page.numberOfCharacters == string.length
        var lines: [Line] = []
        let linked = NSMutableAttributedString(attributedString: attributed)
        if hasGeometry {
            for annotation in page.annotations {
                guard let url = annotation.url, ["https", "http", "mailto"].contains(url.scheme?.lowercased()),
                      let selection = page.selection(for: annotation.bounds) else { continue }
                for index in 0..<selection.numberOfTextRanges(on: page) {
                    let range = selection.range(at: index, on: page)
                    if range.location != NSNotFound, NSMaxRange(range) <= linked.length {
                        linked.addAttribute(.link, value: url, range: range)
                    }
                }
            }
        }
        let box = page.bounds(for: .cropBox)
        let interior = box.insetBy(dx: 0, dy: box.height / 10)
        var removedMargin = false
        var blank = false
        var start = 0
        while start < string.length {
            guard !Task.isCancelled else { return nil }
            var end = 0
            var next = 0
            string.getLineStart(nil, end: &next, contentsEnd: &end, for: NSRange(location: start, length: 0))
            let range = NSRange(location: start, length: end - start)
            start = next
            let text = string.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                blank = true
                continue
            }
            let content = string.range(of: text, options: .literal, range: range)
            let bounds = hasGeometry ? page.characterBounds(at: content.location) : .zero
            // Single-character boxes can be empty or shifted; the line's selection box is reliable.
            if hasGeometry,
               runningText.contains(text) || text.wholeMatch(of: /(?i)(page\s*)?\d+(\s*(of|\/)\s*\d+)?/) != nil,
               let lineBox = page.selection(for: content)?.bounds(for: page), !lineBox.isEmpty,
               !interior.contains(CGPoint(x: lineBox.midX, y: lineBox.midY)) {
                removedMargin = true
                continue
            }
            var html = ""
            var size: CGFloat = 0
            var longest = 0
            var bold = true
            linked.enumerateAttributes(in: content) { attributes, run, stop in
                if Task.isCancelled {
                    stop.pointee = true
                    return
                }
                let font = attributes[.font] as? NSFont
                let traits = font?.fontDescriptor.symbolicTraits ?? []
                let name = font?.fontName.lowercased() ?? ""
                let isBold = traits.contains(.bold) || name.contains("bold") || name.contains("black")
                let italic = traits.contains(.italic) || name.contains("italic") || name.contains("oblique")
                let value = string.substring(with: run)
                if !value.trimmingCharacters(in: .whitespaces).isEmpty {
                    bold = bold && isBold
                    if run.length > longest {
                        longest = run.length
                        size = font?.pointSize ?? 0
                    }
                }
                var fragment = escape(value)
                if italic { fragment = "<em>\(fragment)</em>" }
                if isBold { fragment = "<strong>\(fragment)</strong>" }
                if let color = hex(attributes[.foregroundColor] as? NSColor) {
                    fragment = "<span style=\"color: \(color)\">\(fragment)</span>"
                }
                if let link = attributes[.link] as? URL {
                    let href = escape(link.absoluteString).replacingOccurrences(of: "\"", with: "&quot;")
                    fragment = "<a href=\"\(href)\">\(fragment)</a>"
                }
                html += fragment
            }
            lines.append(Line(text: text, html: html, size: size, bounds: bounds, bold: bold, breakBefore: blank))
            blank = false
        }
        let content = removedMargin ? lines.map(\.text).joined(separator: "\n") : body
        return format(body: content, lines: lines)
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private static func hex(_ color: NSColor?) -> String? {
        guard let rgb = color?.usingColorSpace(.sRGB), rgb.alphaComponent > 0 else { return nil }
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
        guard components.allSatisfy(\.isFinite), components.contains(where: { $0 > 0.02 }) else { return nil }
        return "#" + components.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }

    private static func format(body: String, lines: [Line]) -> Page? {
        guard !Task.isCancelled, !lines.isEmpty else { return nil }
        // The lower median keeps a title from setting the body size on two-line pages.
        let sizes = lines.map(\.size).filter { $0 > 0 }.sorted()
        let normal = sizes.isEmpty ? 0 : sizes[(sizes.count - 1) / 2]
        var html = ""
        var previous: Line?
        for line in lines {
            guard !Task.isCancelled else { return nil }
            let ratio = normal > 0 ? line.size / normal : 1
            if line.text.count <= 120, ratio >= 1.25 || (line.bold && ratio >= 1.1) {
                if previous != nil { html += "</p>" }
                let level = ratio >= 1.7 ? 1 : ratio >= 1.35 ? 2 : 3
                html += "<h\(level)>\(line.html)</h\(level)>"
                previous = nil
                continue
            }
            if let previous {
                let drop = previous.bounds.midY - line.bounds.midY
                let indent = line.bounds.minX - previous.bounds.minX
                let unit = max(previous.size, line.size)
                let marker = line.text.prefixMatch(of: /([•●▪◦‣]|[-*–]\s+|\d+[.)]\s+)/) != nil
                let wraps = !marker && !line.breakBefore && unit > 0 && drop > 0 && drop <= 1.65 * unit
                    && indent < unit && indent > -3 * unit
                if wraps, html.hasSuffix("-"), line.text.first?.isLowercase == true {
                    html.removeLast()
                } else {
                    html += wraps ? " " : "</p><p>"
                }
            } else {
                html += "<p>"
            }
            html += line.html
            previous = line
        }
        if previous != nil { html += "</p>" }
        return Page(body: body, html: html, rich: lines.count > 1 || lines[0].html != escape(lines[0].text))
    }

    // Render only textless pages. Bound the bitmap even for oversized or malformed crop boxes.
    private static func rasterize(_ page: PDFPage) -> CGImage? {
        guard let pdf = page.pageRef else { return nil }
        let box = pdf.getBoxRect(.cropBox)
        let rotated = page.rotation % 180 != 0
        let width = rotated ? box.height : box.width
        let height = rotated ? box.width : box.height
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        let scale = min(3, 3000 / max(width, height))
        let w = Int((width * scale).rounded())
        let h = Int((height * scale).rounded())
        guard w > 0, h > 0, let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        let target = CGRect(x: 0, y: 0, width: w, height: h)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(target)
        context.concatenate(pdf.getDrawingTransform(.cropBox, rect: target, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(pdf)
        return context.makeImage()
    }

    private static func recognize(_ image: CGImage) async -> Page? {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        guard !Task.isCancelled, let observations = try? await request.perform(on: image),
              !Task.isCancelled else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        var lines: [Line] = []
        for observation in observations {
            guard !Task.isCancelled else { return nil }
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.4 else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let bounds = observation.boundingBox.toImageCoordinates(size)
            lines.append(Line(text: text, html: escape(text), size: bounds.height, bounds: bounds))
        }
        let body = lines.map(\.text).joined(separator: "\n")
        guard body.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
        return format(body: body, lines: lines)
    }
}
