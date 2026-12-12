import AppKit
import Observation
import OrionDesignSystem
import SwiftUI

/// The code tab: one file at a time, sent 600 ms after typing stops.
@MainActor
@Observable
final class CodePanelModel {
    private(set) var problem: String?
    private(set) var pill: String?
    private var chosen: String?

    @ObservationIgnored private var session: LiveScreenSession
    @ObservationIgnored private var drafts: [String: String] = [:]
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var editGeneration = 0
    @ObservationIgnored private var pillToken = 0

    /// Edits go out once, after typing stops. Not on each keystroke.
    private static let sendDelay: Duration = .milliseconds(600)

    init(session: LiveScreenSession) {
        self.session = session
    }

    var showsTabs: Bool { session.files.count > 1 }

    /// Entry file first, then the rest in a stable order.
    var paths: [String] {
        let files = session.files
        let others = files.keys.filter { $0 != session.entry }.sorted()
        if files[session.entry] != nil { return [session.entry] + others }
        return others
    }

    var currentPath: String {
        if let chosen, session.files[chosen] != nil { return chosen }
        if session.files[session.entry] != nil { return session.entry }
        return paths.first ?? ""
    }

    var kind: String { session.kind }

    var canEdit: Bool {
        session.editable && session.state == .live && !session.session.isEmpty
    }

    /// Stylesheets skip JS keywords. HTML and React share the JS/JSX rules.
    var highlightKind: String {
        let path = currentPath.lowercased()
        if path.hasSuffix(".css") { return "css" }
        if path.hasSuffix(".html") || path.hasSuffix(".htm") { return "html" }
        return session.kind.isEmpty ? "react" : session.kind
    }

    func text(for path: String) -> String {
        drafts[path] ?? session.files[path] ?? ""
    }

    func select(_ path: String) {
        guard session.files[path] != nil else { return }
        chosen = path
    }

    func tabTitle(_ path: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let twins = paths.filter { ($0.split(separator: "/").last.map(String.init) ?? $0) == name }
        return twins.count > 1 ? path : name
    }

    /// The text view calls this on each edit. The send waits until typing stops.
    func noteTyping(path: String, text: String) {
        guard canEdit, !path.isEmpty else { return }
        let current = drafts[path] ?? session.files[path] ?? ""
        guard text != current else { return }
        drafts[path] = text
        editGeneration += 1
        let generation = editGeneration
        sendTask?.cancel()
        sendTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.sendDelay) } catch { return }
            guard let self, !Task.isCancelled, generation == self.editGeneration else { return }
            await self.send(generation: generation)
        }
    }

    func copyCurrent() { copy(to: .general) }

    func copy(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard pasteboard.setString(text(for: currentPath), forType: .string) else { return }
        showPill("Copied")
    }

    /// Saves the entry file. A screen with several files still saves that one file only.
    func download() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.suggestedName(entry: session.entry, kind: session.kind)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.prompt = "Download"
        if let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
            panel.directoryURL = downloads
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = session.entry.isEmpty ? currentPath : session.entry
        do {
            try text(for: path).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return
        }
        if let notice = Self.downloadNotice(fileCount: session.files.count) {
            showPill(notice)
        }
    }

    static func suggestedName(entry: String, kind: String) -> String {
        let base = entry.split(separator: "/").last.map(String.init) ?? ""
        let ext = kind == "html" ? "html" : "tsx"
        guard !base.isEmpty else { return "screen.\(ext)" }
        if base.contains(".") { return base }
        return "\(base).\(ext)"
    }

    static func downloadNotice(fileCount: Int) -> String? {
        fileCount > 1 ? "Downloaded the main file." : nil
    }

    static func problem(from errors: [String]) -> String {
        var lines: [String] = []
        for error in errors {
            for line in error.split(whereSeparator: \.isNewline) {
                lines.append(String(line))
                if lines.count == 3 { break }
            }
            if lines.count == 3 { break }
        }
        return (["Can't run this yet:"] + lines).joined(separator: "\n")
    }

    private func send(generation: Int) async {
        guard canEdit, generation == editGeneration else { return }
        var files = session.files
        for (path, text) in drafts { files[path] = text }
        guard files != session.files else { return }
        let result = await session.setCode(files)
        guard generation == editGeneration else { return }
        switch result {
        case .ok:
            problem = nil
        case .compileError(let errors):
            problem = Self.problem(from: errors)
        case .error(let message):
            problem = message.isEmpty ? nil : message
        }
    }

    private func showPill(_ text: String) {
        pill = text
        pillToken += 1
        let token = pillToken
        Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self, self.pillToken == token else { return }
            self.pill = nil
        }
    }
}

/// Source for the live screen. Shown from the Tweak | Code switch.
struct CodePanel: View {
    @State private var model: CodePanelModel
    /// Height that reaches the bottom of the dock. Nil until the panel is on screen.
    @State private var fillHeight: CGFloat?
    @Environment(\.colorScheme) private var scheme

    init(session: LiveScreenSession) {
        _model = State(initialValue: CodePanelModel(session: session))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: OrionSpacing.xs) {
            toolbar
            editor
            if let problem = model.problem {
                Text(problem)
                    .font(OrionFont.ui(size: 12))
                    .foregroundStyle(OrionColorRole.danger.resolve(in: scheme))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let pill = model.pill {
                Text(pill)
                    .font(OrionFont.ui(size: 13))
                    .padding(.horizontal, OrionSpacing.md)
                    .padding(.vertical, OrionSpacing.xs)
                    .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(height: fillHeight, alignment: .topLeading)
        .background {
            CodePanelFillProbe { height in
                guard fillHeight.map({ abs($0 - height) > 0.5 }) ?? true else { return }
                fillHeight = height
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// File tabs on the left when a screen has several files. Copy and Download stay on the right.
    private var toolbar: some View {
        HStack(spacing: OrionSpacing.xxs) {
            if model.showsTabs {
                CodeFileTabs(model: model)
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: Inspector.fieldHeight, alignment: .leading)
            } else {
                Spacer(minLength: 0)
            }
            CodePanelIconButton(icon: .copy, label: "Copy", action: model.copyCurrent)
            CodePanelIconButton(icon: .arrowLineDown, label: "Download", action: model.download)
        }
        .frame(minHeight: Inspector.fieldHeight)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var editor: some View {
        let path = model.currentPath
        return CodeTextView(
            text: model.text(for: path),
            file: path,
            kind: model.highlightKind,
            editable: model.canEdit,
            palette: CodePalette(scheme: scheme),
            onType: { model.noteTyping(path: path, text: $0) }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .layoutPriority(1)
        .clipShape(.rect(cornerRadius: OrionRadius.small))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.small)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme))
        }
    }
}

/// A compact inspector icon button. The label is the tooltip and the accessibility name.
private struct CodePanelIconButton: View {
    let icon: OrionIcon
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(label)
            } icon: {
                OrionIconView(icon)
            }
            .labelStyle(.iconOnly)
            .frame(width: Inspector.fieldHeight, height: Inspector.fieldHeight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .layoutPriority(1)
    }
}

private struct CodeFileTabs: View {
    let model: CodePanelModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: OrionSpacing.xxs) {
                ForEach(model.paths, id: \.self) { path in
                    let selected = path == model.currentPath
                    Button(model.tabTitle(path)) { model.select(path) }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .font(OrionFont.ui(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(
                            selected
                                ? OrionColorRole.textPrimary.resolve(in: scheme)
                                : OrionColorRole.textSecondary.resolve(in: scheme))
                        .lineLimit(1)
                        .padding(.horizontal, OrionSpacing.xs)
                        .padding(.vertical, OrionSpacing.xxs)
                        .background(
                            selected ? OrionColorRole.surfaceStrong.resolve(in: scheme) : Color.clear,
                            in: .rect(cornerRadius: OrionRadius.small))
                        .accessibilityLabel(path)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .accessibilityLabel("Files")
    }
}

/// The code tab sits in a scroll view that sizes to its contents, so a flexible frame never
/// hears how tall the dock is. This reads the visible area and stretches the panel to it.
private struct CodePanelFillProbe: NSViewRepresentable {
    var onHeight: (CGFloat) -> Void

    func makeNSView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onHeight = onHeight
        return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
        view.onHeight = onHeight
        view.schedule()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProbeView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height,
              width.isFinite, height.isFinite else { return CGSize(width: 0, height: 0) }
        return CGSize(width: max(0, width), height: max(0, height))
    }

    final class ProbeView: NSView {
        var onHeight: ((CGFloat) -> Void)?
        private var lastHeight: CGFloat = -1
        private var lastVisible: CGFloat = -1
        private var queued = false
        private var watching = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watch()
            schedule()
        }

        override func layout() {
            super.layout()
            if !watching { watch() }
            schedule()
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        func schedule() {
            guard !queued else { return }
            queued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.queued = false
                self.publish()
            }
        }

        private func watch() {
            guard let scroll = inspectorScrollView() else { return }
            let center = NotificationCenter.default
            center.removeObserver(self)
            scroll.contentView.postsBoundsChangedNotifications = true
            center.addObserver(self, selector: #selector(ancestorChanged(_:)), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            if let window {
                center.addObserver(self, selector: #selector(ancestorChanged(_:)), name: NSWindow.didResizeNotification, object: window)
            }
            watching = true
        }

        /// The dock's scroll view, skipping the code editor's own scroller.
        private func inspectorScrollView() -> NSScrollView? {
            var view: NSView? = superview
            while let current = view {
                if let scroll = current as? NSScrollView, !(scroll.documentView is NSTextView) {
                    return scroll
                }
                view = current.superview
            }
            return nil
        }

        @objc private func ancestorChanged(_ notification: Notification) {
            if notification.name == NSView.boundsDidChangeNotification || notification.name == NSWindow.didResizeNotification {
                schedule()
            }
        }

        private func publish() {
            guard window != nil, bounds.height > 1, let reading = Self.reading(of: self) else { return }
            let visibleChanged = abs(reading.visible - lastVisible) > 0.5
            let heightChanged = abs(reading.height - lastHeight) > 0.5
            guard heightChanged else { return }
            // A dock resize always applies. A tiny change with the dock still the same size is
            // this panel's own layout settling, and applying it would bounce.
            if !visibleChanged, lastHeight > 0, abs(reading.height - lastHeight) < 24 { return }
            lastHeight = reading.height
            lastVisible = reading.visible
            onHeight?(reading.height)
        }

        /// The dock's visible height and the panel height that meets its bottom edge.
        static func reading(of view: ProbeView) -> (height: CGFloat, visible: CGFloat)? {
            guard let scroll = view.inspectorScrollView() else { return nil }
            let clip = scroll.contentView
            let panel = view.convert(view.bounds, to: clip)
            let visible = clip.bounds
            guard panel.width > 1, visible.height > 1, visible.width <= Inspector.width + 8 else { return nil }
            guard let height = Self.height(visible: visible, panel: panel, flipped: clip.isFlipped, bottomInset: OrionSpacing.sm) else { return nil }
            return (height, visible.height)
        }

        /// Height from the panel's top to the visible bottom, leaving the container's padding.
        static func height(visible: CGRect, panel: CGRect, flipped: Bool, bottomInset: CGFloat) -> CGFloat? {
            let top = flipped ? panel.minY - visible.minY : visible.maxY - panel.maxY
            guard top.isFinite, top >= -1 else { return nil }
            let height = visible.height - max(0, top) - bottomInset
            guard height.isFinite, height > 1 else { return nil }
            return height
        }
    }
}
