import AppKit
import OrionAppCore
import OrionDesignSystem
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// Imported documents and Waly share the same locally saved writing surface.
struct DocsPane: View {
    let frame: FrameModel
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
                pad
                    .onChange(of: docs.current?.id) { editorFailed = false }
            }
        }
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
        .font(OrionFont.ui(size: OrionTextStyle.caption.size))
        .padding(OrionSpacing.xs)
        .padding(.trailing, OrionSpacing.xl)
    }

    private var pad: some View {
        VStack(spacing: 0) {
            HStack(spacing: OrionSpacing.sm) {
                DocumentSwitcher(docs: docs, frame: frame)
                Spacer(minLength: OrionSpacing.xs)
                Button(action: importFile) {
                    OrionIconView(.fileArrowUp)
                        .padding(.horizontal, OrionSpacing.xs)
                        .padding(.vertical, OrionSpacing.xxs)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Import a document")
                .accessibilityLabel("Import a document")
            }
            .padding(.leading, OrionSpacing.md)
            .padding(.trailing, OrionSpacing.xxl)
            .padding(.vertical, OrionSpacing.xxs)
            if let error = docs.saveError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
            if editorFailed {
                ContentUnavailableView {
                    Label("Editor unavailable", systemImage: "doc.text")
                } actions: {
                    Button("Reload editor") { editorFailed = false }
                }
            } else if let entry = docs.current {
                DocumentEditor(docs: docs, entry: entry, failed: $editorFailed)
                    .id(entry.id)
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
        panel.prompt = "Import"
        let window = docs.editor?.window ?? NSApp.keyWindow
        Task { @MainActor in
            let result: NSApplication.ModalResponse
            if let window {
                result = await panel.beginSheetModal(for: window)
            } else {
                result = await panel.begin()
            }
            guard result == .OK, let url = panel.url else { return }
            importDocument(url)
        }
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
