import OrionAppCore
import OrionDesignSystem
import SwiftUI

struct DocumentSwitcher: View {
    let docs: WorkspaceDocsModel
    let frame: FrameModel
    @State private var presented = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            presented = true
        } label: {
            HStack(spacing: OrionSpacing.xxs) {
                Text(docs.current?.title ?? "Untitled")
                    .font(OrionFont.ui(size: OrionTextStyle.label.size, weight: .semibold))
                    .lineLimit(1)
                OrionIconView(.caretDown)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            .padding(.vertical, OrionSpacing.xxs)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Switch documents")
        .accessibilityHint("Show project documents")
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            DocumentPicker(docs: docs, frame: frame) { presented = false }
        }
        .onChange(of: docs.current?.id) { presented = false }
    }
}

struct DocumentPicker: View {
    let docs: WorkspaceDocsModel
    let frame: FrameModel
    let close: () -> Void
    @State private var query = ""
    @FocusState private var searching: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let matches = docs.documents.matching(query)
        return VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            HStack(spacing: OrionSpacing.xs) {
                OrionIconView(.magnifyingGlass)
                TextField("Search documents", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onSubmit {
                        if let first = matches.first { open(first) }
                    }
            }
            .padding(OrionSpacing.xs)
            Divider()
            if matches.isEmpty {
                Text("No matching documents")
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .padding(OrionSpacing.xs)
            } else {
                ScrollView {
                    VStack(spacing: OrionSpacing.xxs) {
                        ForEach(matches) { entry in row(entry) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: OrionSize.contentWidth / 2)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Button {
                close()
                docs.newDocument()
            } label: {
                HStack(spacing: OrionSpacing.xs) {
                    OrionIconView(.plus)
                    Text("New document")
                    Spacer()
                }
                .padding(OrionSpacing.xs)
                .contentShape(.rect)
            }
            .help("New document (⌘N)")
        }
        .buttonStyle(.plain)
        .padding(OrionSpacing.xs)
        .frame(width: OrionSize.contentWidth / 2)
        .onAppear { searching = true }
    }

    private func row(_ entry: WorkspaceDocuments.Entry) -> some View {
        let selected = entry.id == docs.current?.id
        return HStack(spacing: OrionSpacing.xs) {
            Button {
                open(entry)
            } label: {
                HStack(spacing: OrionSpacing.xs) {
                    OrionIconView(.check).opacity(selected ? 1 : 0)
                    Text(entry.title).lineLimit(1)
                    Spacer()
                }
                .contentShape(.rect)
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(entry.title)
            Button {
                close()
                frame.documentAction = .rename(docs, entry)
            } label: { OrionIconView(.pencil).contentShape(.rect) }
            .accessibilityLabel("Rename \(entry.title)")
            .help("Rename")
            Button {
                close()
                frame.documentAction = .delete(docs, entry)
            } label: { OrionIconView(.trash).contentShape(.rect) }
            .accessibilityLabel("Delete \(entry.title)")
            .help("Delete")
        }
        .padding(OrionSpacing.xs)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: OrionRadius.small)
                    .fill(OrionColorRole.surfaceStrong.resolve(in: scheme))
            }
        }
    }

    private func open(_ entry: WorkspaceDocuments.Entry) {
        close()
        docs.select(entry.id)
    }
}

enum DocumentAction {
    case rename(WorkspaceDocsModel, WorkspaceDocuments.Entry)
    case delete(WorkspaceDocsModel, WorkspaceDocuments.Entry)
}

struct DocumentDialog: View {
    let action: DocumentAction
    let close: () -> Void
    @State private var name = ""
    @FocusState private var editing: Bool

    var body: some View {
        switch action {
        case .rename(let docs, let entry):
            OrionDialog(
                title: Text("Rename document"),
                actionTitle: "Rename",
                canConfirm: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                onCancel: close,
                onConfirm: {
                    docs.rename(entry.id, to: name)
                    close()
                }
            ) {
                TextField("Document title", text: $name)
                    .orionDialogField()
                    .focused($editing)
            }
            .onAppear {
                name = entry.title
                editing = true
            }
        case .delete(let docs, let entry):
            OrionDialog(
                title: Text("Delete document?"),
                message: Text("“\(entry.title)” will be removed from this project. This can’t be undone."),
                actionTitle: "Delete",
                isDestructive: true,
                onCancel: close,
                onConfirm: {
                    docs.delete(entry.id)
                    close()
                }
            ) {
                EmptyView()
            }
        }
    }
}
