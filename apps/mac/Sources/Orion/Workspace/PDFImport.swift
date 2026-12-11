import AppKit
import PDFKit

extension DocumentImporter {
    private struct Line {
        let text: NSAttributedString
        let bounds: CGRect
        let size: CGFloat
        let page: Int
        let margin: Bool

        var key: String { text.string.trimmingCharacters(in: .whitespacesAndNewlines) }

        var isPageNumber: Bool {
            margin && key.range(of: #"(?i)^[-–— ]*(page\s*)?\d+(\s*(of|/)\s*\d+)?[-–— ]*$"#,
                                options: .regularExpression) != nil
        }
    }

    static func pdf(_ data: Data) throws -> NSAttributedString {
        guard let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var lines: [Line] = []
        var margins: [String: Set<Int>] = [:]
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { throw CocoaError(.fileReadCorruptFile) }
            let box = page.bounds(for: .cropBox)
            let all = NSRange(location: 0, length: page.numberOfCharacters)
            guard all.length > 0, let selection = page.selection(for: all) else { continue }
            let links = page.annotations.filter { $0.url != nil }
            for part in selection.selectionsByLine() {
                guard let text = part.attributedString, text.length > 0 else { continue }
                let bounds = part.bounds(for: page)
                let margin = bounds.midY < box.minY + box.height * 0.10 || bounds.midY > box.maxY - box.height * 0.10
                let font = text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
                let attributed = NSMutableAttributedString(attributedString: text)
                for link in links where link.bounds.intersects(bounds) {
                    guard let url = link.url, let label = page.selection(for: link.bounds)?.string else { continue }
                    let range = (text.string as NSString).range(of: label)
                    if range.location != NSNotFound { attributed.addAttribute(.link, value: url, range: range) }
                }
                let line = Line(text: attributed, bounds: bounds, size: font?.pointSize ?? 12, page: index, margin: margin)
                guard !line.key.isEmpty, !line.isPageNumber else { continue }
                if margin { margins[line.key, default: []].insert(index) }
                lines.append(line)
            }
        }
        lines.removeAll { $0.margin && (margins[$0.key]?.count ?? 0) > 1 }
        guard !lines.isEmpty else { return styled("This PDF has no selectable text") }

        // Use the most common size after removing running matter.
        var counts: [CGFloat: Int] = [:]
        for line in lines { counts[line.size.rounded(), default: 0] += 1 }
        let body = counts.keys.sorted().max { counts[$0, default: 0] < counts[$1, default: 0] } ?? 12
        let output = NSMutableAttributedString()
        var previous: Line?
        var previousHeading = false
        for line in lines {
            let heading = line.size > body * 1.18 ? (line.size >= body * 1.6 ? 1 : 2) : 0
            let marker = line.key.range(of: #"^([•●▪◦‣]|[-*–]\s+|\d+[.)]\s+)"#, options: .regularExpression)
            if let last = previous {
                let distance = last.bounds.midY - line.bounds.midY
                let wrapped = last.page == line.page && distance > 0 && distance < body * 1.55
                    && line.bounds.minX <= last.bounds.minX + body * 2
                let hyphenated = last.key.hasSuffix("-") && line.key.first?.isLowercase == true
                let sameRow = last.page == line.page && abs(distance) < body * 0.4
                    && line.bounds.minX > last.bounds.maxX
                if sameRow {
                    output.append(styled("\t"))
                } else if !previousHeading, heading == 0, marker == nil, wrapped || (last.page != line.page && hyphenated) {
                    if hyphenated {
                        output.deleteCharacters(in: NSRange(location: output.length - 1, length: 1))
                    } else {
                        output.append(styled(" "))
                    }
                } else {
                    output.append(styled("\n"))
                }
            }
            var content = line.key
            if let marker, content.first?.isNumber != true {
                output.append(styled("• "))
                content = content[marker.upperBound...].trimmingCharacters(in: .whitespaces)
            }
            let range = (line.text.string as NSString).range(of: content)
            if !content.isEmpty, range.location != NSNotFound {
                line.text.enumerateAttributes(in: range) { attributes, span, _ in
                    let font = attributes[.font] as? NSFont
                    let traits = font?.fontDescriptor.symbolicTraits ?? []
                    output.append(styled((line.text.string as NSString).substring(with: span), heading: heading,
                                         bold: traits.contains(.bold), italic: traits.contains(.italic),
                                         link: attributes[.link] as? URL))
                }
            }
            previous = line
            previousHeading = heading > 0
        }
        addLinks(to: output)
        return output
    }
}
