import SwiftUI

/// File ▸ New Project (⌘N), New Chat Tab (⌘T), View ▸ Hide/Show Sidebar (⌃⌘S),
/// and Inspiration tile size (⌘+ / ⌘−).
struct FrameCommands: Commands {
    let frame: FrameModel
    let inspiration: InspirationModel

    private var activeDocs: WorkspaceDocsModel? {
        guard frame.showsWorkspace, let project = frame.currentProject else { return nil }
        let model = frame.workspace(for: project.id)
        return model.acceptsDocumentShortcuts ? model.docs : nil
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            if let docs = activeDocs {
                Button("New Document") { docs.newDocument() }
                    .keyboardShortcut("n")
                    .disabled(frame.isShowingDialog)
                Button("New Project") { frame.isCreatingProject = true }
                    .disabled(!frame.isAvailable || frame.isShowingDialog)
            } else {
                Button("New Project") { frame.isCreatingProject = true }
                    .keyboardShortcut("n")
                    .disabled(!frame.isAvailable || frame.isShowingDialog)
            }
        }
        CommandGroup(replacing: .sidebar) {
            Button(frame.isSidebarOpen ? "Hide Sidebar" : "Show Sidebar") {
                frame.toggleSidebar()
            }
            .keyboardShortcut("s", modifiers: [.control, .command])
            .disabled(!frame.isAvailable || frame.showsWorkspace)
        }
        CommandGroup(after: .sidebar) {
            Toggle("Classic View", isOn: Binding(get: { frame.isClassicProjectView },
                                                 set: { frame.isClassicProjectView = $0 }))
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(frame.currentProject == nil)
            Button("Bigger Tiles") { inspiration.biggerTiles() }
                .keyboardShortcut("+", modifiers: [.command])
                .disabled(frame.destination != .inspiration)
            Button("Smaller Tiles") { inspiration.smallerTiles() }
                .keyboardShortcut("-", modifiers: [.command])
                .disabled(frame.destination != .inspiration)
        }
    }
}
