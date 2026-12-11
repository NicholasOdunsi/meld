import Foundation
import OrionAppCore

enum WorkspaceDocumentImport: Sendable {
    case pdf, markdown, richText

    init?(url: URL) {
        switch url.pathExtension.lowercased() {
        case "pdf": self = .pdf
        case "md", "markdown", "mdown", "mkd": self = .markdown
        default:
            guard RichFileImport.supports(url) else { return nil }
            self = .richText
        }
    }

    /// Hold sandbox access through extraction, including OCR.
    @concurrent
    func extract(from url: URL) async -> WorkspaceDoc? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        switch self {
        case .richText: return await RichFileImport.extract(from: url)
        case .pdf: return await WorkspacePDFImport.extract(from: url)
        case .markdown:
            // Keep all whitespace, including Markdown hard breaks and indentation.
            guard let source = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return WorkspaceDoc(title: url.deletingPathExtension().lastPathComponent, body: source)
        }
    }
}
