import Foundation
import OrionAppCore

enum WorkspaceDocumentImport: Sendable {
    case pdf, markdown, richText, attachment

    init?(url: URL) {
        guard url.isFileURL else { return nil }
        switch url.pathExtension.lowercased() {
        case "pdf": self = .pdf
        case "md", "markdown", "mdown", "mkd": self = .markdown
        default:
            self = RichFileImport.supports(url) ? .richText : .attachment
        }
    }

    /// Keep a local original even if there is no text to recover.
    @concurrent
    func importDraft(from url: URL, originals: URL) async -> WorkspaceDoc {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let directory = originals.appending(path: UUID().uuidString)
        let copy = directory.appending(path: url.lastPathComponent)
        let source: URL
        do {
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            guard info.isRegularFile == true || (url.pathExtension.lowercased() == "rtfd" && info.isDirectory == true)
            else { throw CocoaError(.fileReadUnsupportedScheme) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            source = copy
        } catch {
            source = url
        }
        let content = await extract(from: source)
        var draft = content ?? WorkspaceDoc(title: url.deletingPathExtension().lastPathComponent, body: "")
        draft.originalFile = source
        draft.importFailed = content == nil
        if Task.isCancelled { try? FileManager.default.removeItem(at: directory) }
        return draft
    }

    private func extract(from url: URL) async -> WorkspaceDoc? {
        switch self {
        case .attachment: return nil
        case .richText: return await RichFileImport.extract(from: url)
        case .pdf: return await WorkspacePDFImport.extract(from: url)
        case .markdown:
            // Keep all whitespace, including Markdown hard breaks and indentation.
            guard let source = RichFileImport.readText(url) else { return nil }
            return WorkspaceDoc(title: url.deletingPathExtension().lastPathComponent, body: source)
        }
    }
}
