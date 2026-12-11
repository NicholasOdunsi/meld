import AppKit

private extension XMLElement {
    func child(_ name: String) -> XMLElement? { elements(forName: "w:" + name).first }
    func value(_ name: String = "val") -> String? { attribute(forName: "w:" + name)?.stringValue }
    func enabled(_ name: String) -> Bool {
        guard let property = child(name) else { return false }
        return !["0", "false", "off"].contains(property.value())
    }
}

extension DocumentImporter {
    // AppKit's DOCX reader drops hyperlink targets and can turn numbering into bullets.
    // Read only the XML parts we need, never expanding archive paths onto disk.
    private static func part(_ path: String, in file: URL) throws -> XMLElement? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", "-P", "", file.path, "word/" + path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        var data = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            guard data.count + chunk.count <= 32 * 1024 * 1024 else {
                process.terminate()
                throw CocoaError(.fileReadTooLarge)
            }
            data.append(chunk)
        }
        process.waitUntilExit()
        if process.terminationStatus == 11 { return nil } // optional part absent
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
        return try XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever).rootElement()
    }

    static func word(_ file: URL) throws -> NSAttributedString {
        guard let body = try part("document.xml", in: file)?.child("body") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let relationships = try part("_rels/document.xml.rels", in: file)
        var links: [String: URL] = [:]
        for item in relationships?.elements(forName: "Relationship") ?? [] {
            if let id = item.attribute(forName: "Id")?.stringValue,
               let target = item.attribute(forName: "Target")?.stringValue {
                links[id] = URL(string: target)
            }
        }
        let numbering = try part("numbering.xml", in: file)
        var formats: [String: String] = [:]
        for list in numbering?.elements(forName: "w:num") ?? [] {
            guard let id = list.value("numId"), let definition = list.child("abstractNumId")?.value(),
                  let abstract = numbering?.elements(forName: "w:abstractNum").first(where: {
                      $0.value("abstractNumId") == definition
                  }) else { continue }
            for level in abstract.elements(forName: "w:lvl") {
                formats[id + ":" + (level.value("ilvl") ?? "0")] = level.child("numFmt")?.value()
            }
        }
        var styles: [String: XMLElement] = [:]
        for style in try part("styles.xml", in: file)?.elements(forName: "w:style") ?? [] {
            if let id = style.value("styleId") { styles[id] = style }
        }
        let result = NSMutableAttributedString()
        var counters: [String: Int] = [:]
        var nextCell = false
        func visit(_ node: XMLElement, heading: Int = 0, bold: Bool = false, italic: Bool = false, link: URL? = nil) {
            var level = heading
            var target = link
            let run = node.child("rPr")
            switch node.localName {
            case "p":
                if result.length > 0 { result.append(styled(nextCell ? "\t" : "\n")) }
                nextCell = false
                let props = node.child("pPr")
                let id = props?.child("pStyle")?.value() ?? ""
                let style = styles[id]
                let name = (style?.child("name")?.value() ?? id).lowercased()
                if name.hasPrefix("heading") || name == "title" { level = name.last?.wholeNumberValue ?? 1 }
                let numbering = props?.child("numPr") ?? style?.child("pPr")?.child("numPr")
                if let list = numbering?.child("numId")?.value(), list != "0" {
                    let key = list + ":" + (numbering?.child("ilvl")?.value() ?? "0")
                    counters[key, default: 0] += 1
                    result.append(styled(formats[key] == "bullet" ? "• " : "\(counters[key, default: 1]). "))
                } else if name.contains("bullet") {
                    result.append(styled("• "))
                }
            case "tr": nextCell = false
            case "hyperlink":
                if let id = node.attribute(forName: "r:id")?.stringValue { target = links[id] }
            case "t":
                result.append(styled(node.stringValue ?? "", heading: heading, bold: bold, italic: italic, link: link))
            case "tab": result.append(styled("\t"))
            case "br", "cr": result.append(styled("\n"))
            case "del", "drawing", "pict", "pPr", "rPr": return
            default: break
            }
            for case let child as XMLElement in node.children ?? [] {
                visit(child, heading: level, bold: bold || run?.enabled("b") == true,
                      italic: italic || run?.enabled("i") == true, link: target)
            }
            if node.localName == "tc" { nextCell = true }
            if node.localName == "tr" { nextCell = false }
        }
        visit(body)
        return result
    }
}
