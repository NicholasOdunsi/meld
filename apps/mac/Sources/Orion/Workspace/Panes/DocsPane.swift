import AppKit
import OrionAppCore
import OrionDesignSystem
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// Imported documents and Waly share the same locally saved writing surface.
struct DocsPane: View {
    let docs: WorkspaceDocsModel
    let importDocument: @MainActor @Sendable (URL) -> Void
    let isImportingDocument: Bool
    let documentImportMessage: String?
    @Binding var droppedFile: URL?
    @Binding var droppedText: String?
    @State private var editorFailed = false

    var body: some View {
        Group {
            if let droppedFile {
                VStack(spacing: 0) {
                    previewHeader(droppedFile.lastPathComponent)
                    if let documentImportMessage {
                        Text(documentImportMessage).font(.caption).foregroundStyle(.secondary)
                    }
                    if isImportingDocument {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if WorkspaceDocumentImport(url: droppedFile) == nil {
                        QuickLookView(url: droppedFile)
                    }
                }
            } else if let droppedText {
                VStack(spacing: 0) {
                    previewHeader("Dropped text")
                    ScrollView {
                        Text(droppedText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(OrionSpacing.md)
                    }
                }
            } else {
                pad.id(docs.current?.id)
                    .onChange(of: docs.current?.id) { editorFailed = false }
            }
        }
    }

    private func binding(_ field: WritableKeyPath<WorkspaceDoc, String>) -> Binding<String> {
        let id = docs.current?.id
        return Binding(
            get: { docs.current?.doc[keyPath: field] ?? "" },
            set: { value in
                guard let current = docs.current, current.id == id else { return }
                var updated = current.doc
                guard updated[keyPath: field] != value else { return }
                updated[keyPath: field] = value
                docs.replace(current, with: updated)
            }
        )
    }

    private func previewHeader(_ title: String) -> some View {
        HStack {
            Button {
                droppedFile = nil
                droppedText = nil
            } label: {
                HStack(spacing: OrionSpacing.xxs) { OrionIconView(.caretLeft); Text("Your doc") }
            }
            .buttonStyle(.plain)
            Spacer()
            Text(title).foregroundStyle(.secondary)
        }
        .font(OrionFont.ui(size: 12))
        .padding(OrionSpacing.xs)
        .padding(.trailing, OrionSpacing.xl)
    }

    private var pad: some View {
        VStack(spacing: 0) {
            HStack(spacing: OrionSpacing.sm) {
                TextField("Untitled", text: binding(\.title))
                    .textFieldStyle(.plain)
                    .font(OrionFont.ui(size: 20, weight: .semibold))
                    .accessibilityLabel("Document title")
                Button(action: importFile) {
                    OrionIconView(.fileArrowUp)
                }
                .buttonStyle(.plain)
                .help("Import a document")
                .accessibilityLabel("Import a document")
                Menu {
                    Button("New document") { docs.create(.empty) }
                    Button("Import a file…", action: importFile)
                    Divider()
                    ForEach(docs.documents.entries) { entry in
                        Button {
                            docs.select(entry.id)
                        } label: {
                            let title = entry.doc.title.isEmpty ? "Untitled" : entry.doc.title
                            if entry.id == docs.current?.id {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Documents")
                .accessibilityLabel("Documents")
            }
            .padding(.leading, OrionSpacing.md)
            .padding(.trailing, OrionSpacing.xxl)
            .padding(.vertical, OrionSpacing.sm)
            if let error = docs.saveError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
            if let doc = docs.current?.doc, let url = doc.originalFile {
                HStack(spacing: OrionSpacing.xs) {
                    if doc.importFailed == true { Text("No readable text was found. You can type here.") }
                    Button(url.lastPathComponent) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        .buttonStyle(.link)
                        .help("Show original in Finder")
                }
                .font(.caption)
            }
            if editorFailed {
                ContentUnavailableView {
                    Label("Editor unavailable", systemImage: "doc.text")
                } actions: {
                    Button("Reload editor") { editorFailed = false }
                }
            } else if let entry = docs.current {
                DocumentEditor(docs: docs, entry: entry, failed: $editorFailed)
                    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                        guard let provider = providers.first else { return false }
                        let open = importDocument
                        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { value, _ in
                            let url = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                            if let url, url.isFileURL { Task { @MainActor in open(url) } }
                        }
                        return true
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { importDocument(url) }
    }
}

private struct QuickLookView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal) ?? QLPreviewView()
        view.previewItem = url as NSURL
        return view
    }
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? NSURL) != url as NSURL { view.previewItem = url as NSURL }
    }
}
