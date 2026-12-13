import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// View rects of Star areas whose preview is running, keyed by the task id in `running`.
/// The rect is the frame in view points, inset by 2 scene points.
func starPreviewRects(elements: [BoardElement], camera: BoardCamera, running: Set<String>) -> [String: CGRect] {
    let wanted = Dictionary(running.map { ($0.lowercased(), $0) }, uniquingKeysWith: { _, later in later })
    guard !wanted.isEmpty else { return [:] }
    var rects: [String: CGRect] = [:]
    for element in elements where element.kind == .frame && !element.isDeleted {
        guard let suffix = starSectionTaskID(element.id), let taskID = wanted[suffix] else { continue }
        rects[taskID] = starPreviewViewRect(of: element, camera: camera)
    }
    return rects
}

/// True when the page should stay hidden. The preview needs 120 × 80 view points.
func starPreviewHidesPage(_ rect: CGRect) -> Bool {
    guard rect.width.isFinite, rect.height.isFinite else { return true }
    return rect.width < 120 || rect.height < 80
}

func starSectionTaskID(_ elementID: String) -> String? {
    let id = elementID.lowercased()
    let prefix = "star-section-"
    guard id.hasPrefix(prefix) else { return nil }
    let suffix = String(id.dropFirst(prefix.count))
    return suffix.isEmpty ? nil : suffix
}

let starPreviewHeaderHeight = OrionSize.minimumHitTarget
let starPreviewHeaderMinWidth = OrionSpacing.xxl * 6 + OrionSpacing.lg

func starPreviewHeaderFrame(for page: CGRect) -> CGRect {
    let width = max(page.width, starPreviewHeaderMinWidth)
    return CGRect(x: page.minX, y: page.minY - starPreviewHeaderHeight, width: width, height: starPreviewHeaderHeight)
}

private func starPreviewViewRect(of element: BoardElement, camera: BoardCamera) -> CGRect {
    let box = BoardGeometry.box(of: element)
    let origin = camera.toView(CGPoint(x: box.minX, y: box.minY))
    let zoom = CGFloat(camera.zoom)
    let view = CGRect(x: origin.x, y: origin.y, width: box.width * zoom, height: box.height * zoom)
    return view.insetBy(dx: 2 * zoom, dy: 2 * zoom)
}

/// Build previews drawn in each running Star area. The edit panel lives in `InspectorDock`.
struct StarPreviewLayer: View {
    let store: BoardStore
    let frame: FrameModel
    @Environment(\.colorScheme) private var scheme

    init(store: BoardStore, frame: FrameModel) {
        self.store = store
        self.frame = frame
    }

    var body: some View {
        StarPreviewSurface(hotRects: hotRects) {
            ZStack(alignment: .topLeading) {
                ForEach(pages) { page in
                    PlacedStarPreview(page: page, store: store, frame: frame)
                }
                SizesLayer(store: store, frame: frame)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.colorScheme, scheme)
        }
        .overlay {
            CheckpointChrome(
                checkpoints: frame.checkpointing, editor: frame.previewEditor, locked: frame.previewEditLockReason
            )
        }
        .onAppear(perform: stopEndedPreview)
        .onChange(of: runningIDs) { _, _ in stopEndedPreview() }
        .onDisappear { frame.previewEditor.stop() }
    }

    private var pages: [StarPreviewPage] {
        let rects = starPreviewRects(elements: store.elements, camera: store.camera, running: runningIDs)
        return rects.keys.sorted().compactMap { taskID in
            guard let rect = rects[taskID], rect.isFinite, let url = frame.buildPreview.runningURL(for: taskID) else { return nil }
            let title = frame.visibleStream?.stars.first { $0.id.lowercased() == taskID.lowercased() }?.title ?? ""
            return StarPreviewPage(taskID: taskID, rect: rect, url: url, title: title)
        }
    }

    private var runningIDs: Set<String> {
        var ids: Set<String> = []
        for element in store.elements where element.kind == .frame && !element.isDeleted {
            guard let suffix = starSectionTaskID(element.id) else { continue }
            if frame.buildPreview.runningURL(for: suffix) != nil {
                ids.insert(suffix)
            } else if let star = frame.visibleStream?.stars.first(where: { $0.id.lowercased() == suffix }),
                      frame.buildPreview.runningURL(for: star.id) != nil {
                ids.insert(star.id)
            }
        }
        return ids
    }

    private var hotRects: [CGRect] {
        let bounds = CGRect(origin: CGPoint.zero, size: store.viewSize)
        var rects: [CGRect] = []
        for page in pages {
            let header = starPreviewHeaderFrame(for: page.rect).intersection(bounds)
            if header.width > 1, header.height > 1 { rects.append(header) }
            if store.tool == .select, !starPreviewHidesPage(page.rect) {
                let area = page.rect.intersection(bounds)
                if area.width > 1, area.height > 1 { rects.append(area) }
            }
        }
        if store.tool == .select {
            for placement in visibleSizePreviews(elements: store.elements, camera: store.camera, frame: frame) {
                let area = placement.view.intersection(bounds)
                if area.width > 1, area.height > 1 { rects.append(area) }
            }
        }
        return rects
    }

    private func stopEndedPreview() {
        guard let starID = frame.previewEditor.starID else { return }
        let live = runningIDs.contains(starID) || runningIDs.contains { $0.lowercased() == starID.lowercased() }
        if !live { frame.previewEditor.stop() }
    }
}

private struct StarPreviewPage: Identifiable {
    var id: String { taskID }
    let taskID: String
    let rect: CGRect
    let url: URL
    let title: String
}

private struct PlacedStarPreview: View {
    let page: StarPreviewPage
    let store: BoardStore
    let frame: FrameModel

    var body: some View {
        let editor = frame.previewEditor
        let editing = editor.starID == page.taskID
        let lock = frame.previewEditLockReason(page.taskID)
        let fields = editing && lock == nil ? editor.selection?.fields : nil
        let showsPage = !starPreviewHidesPage(page.rect)
        let interactive = store.tool == .select && showsPage
        StarAreaPreview(
            title: page.title,
            mapStatus: SiteFlowMapper.statusText(frame.siteFlowMapper.phase(for: page.taskID)),
            page: page.rect,
            editing: editing,
            editEnabled: editing || lock == nil,
            editHelp: lock ?? "Edit preview",
            sizesOn: sizesOn,
            sizesEnabled: previewRunning,
            onSizes: { toggleSizes() },
            onToggle: { editor.toggle(page.taskID) },
            onOpen: { NSWorkspace.shared.open(page.url) }
        ) {
            if showsPage {
                let scale = max(CGFloat(store.camera.zoom), 0.01)
                CanvasLivePreview(
                    url: page.url,
                    editing: editing,
                    textEditable: fields?["text"]?.editable == true,
                    resizable: fields?["width"]?.editable == true && fields?["height"]?.editable == true,
                    circle: CanvasLivePreview.CircleAnchor(
                        elementID: starElement?.id ?? "star-section-\(page.taskID.lowercased())",
                        taskID: page.taskID,
                        closesStarPreview: true,
                        frame: page.rect,
                        cssZoom: store.camera.zoom,
                        snapshotScale: store.camera.zoom,
                        active: true
                    )
                ) { message in
                    guard editor.starID == page.taskID, frame.buildPreview.runningURL(for: page.taskID) == page.url else { return }
                    editor.receive(message)
                }
                .frame(width: page.rect.width / scale, height: page.rect.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: page.rect.width, height: page.rect.height, alignment: .topLeading)
                .clipShape(.rect(cornerRadius: OrionRadius.medium))
                .overlay {
                    RoundedRectangle(cornerRadius: OrionRadius.medium)
                        .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: OrionSize.border)
                        .allowsHitTesting(false)
                }
                .allowsHitTesting(interactive)
                .id(page.url)
            } else {
                Text("Zoom in to use the preview")
                    .font(OrionFont.ui(size: 13))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .multilineTextAlignment(.center)
                    .fixedSize()
                    .allowsHitTesting(false)
            }
        }
        .offset(x: page.rect.minX, y: page.rect.minY - starPreviewHeaderHeight)
    }

    private var starElement: BoardElement? {
        store.elements.first { element in
            guard element.kind == .frame, !element.isDeleted, let taskID = PreviewSizes.taskID(of: element.id) else { return false }
            return taskID.lowercased() == page.taskID.lowercased()
        }
    }

    private var sizesOn: Bool {
        guard let taskID = starElement.flatMap({ PreviewSizes.taskID(of: $0.id) }) else { return false }
        return !PreviewSizes.existing(for: taskID, in: store.elements).isEmpty
    }

    private var previewRunning: Bool {
        frame.buildPreview.runningURL(for: page.taskID) != nil
    }

    private func toggleSizes() {
        guard previewRunning, let starElement else { return }
        togglePreviewSizes(of: starElement, in: store)
    }

    @Environment(\.colorScheme) private var scheme
}

struct StarAreaPreview<Page: View>: View {
    let title: String
    /// "Reading your code…" while the site's pages are being mapped into flows.
    var mapStatus: String? = nil
    let page: CGRect
    let editing: Bool
    let editEnabled: Bool
    let editHelp: String
    let sizesOn: Bool
    let sizesEnabled: Bool
    let onSizes: () -> Void
    let onToggle: () -> Void
    let onOpen: () -> Void
    @ViewBuilder var pageContent: () -> Page
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            pageContent()
                .frame(width: page.width, height: max(page.height, 0), alignment: .center)
        }
        .frame(width: max(page.width, starPreviewHeaderMinWidth), alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: OrionSpacing.xs) {
            if !title.isEmpty {
                Text(title)
                    .lineLimit(1)
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            }
            if let mapStatus {
                Text(mapStatus)
                    .font(OrionFont.ui(size: 12))
                    .lineLimit(1)
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            Spacer(minLength: OrionSpacing.xs)
            SizesToggleButton(on: sizesOn, enabled: sizesEnabled, action: onSizes)
            Button(action: onToggle) {
                HStack(spacing: OrionSpacing.xxs) {
                    OrionIconView(.pencil)
                    Text("Edit preview")
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle((editing ? OrionColorRole.accent : OrionColorRole.textSecondary).resolve(in: scheme))
                .frame(height: starPreviewHeaderHeight)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!editEnabled)
            .help(editEnabled ? "Edit preview" : editHelp)
            .accessibilityLabel("Edit preview")
            .accessibilityAddTraits(editing ? .isSelected : [])
            Button(action: onOpen) {
                OrionIconView(.globe)
                    .frame(width: OrionSize.minimumHitTarget, height: starPreviewHeaderHeight)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            .help("Open in Browser")
            .accessibilityLabel("Open in Browser")
        }
        .font(OrionFont.ui(size: 13, weight: .semibold))
        .padding(.horizontal, OrionSpacing.sm)
        .frame(height: starPreviewHeaderHeight)
        .frame(maxWidth: .infinity)
        .background(WorkspaceChrome.surface(in: scheme), in: .rect(cornerRadius: OrionRadius.small))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.small)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: OrionSize.border)
                .allowsHitTesting(false)
        }
        .contentShape(.rect)
    }

}

/// Full-canvas host. Clicks outside a Star header or its page fall through to the board.
private struct StarPreviewSurface<Content: View>: NSViewRepresentable {
    var hotRects: [CGRect]
    var content: Content

    init(hotRects: [CGRect], @ViewBuilder content: () -> Content) {
        self.hotRects = hotRects
        self.content = content()
    }

    func makeNSView(context: Context) -> StarPreviewHost<Content> {
        let host = StarPreviewHost(rootView: content)
        host.hotRects = hotRects
        return host
    }

    func updateNSView(_ host: StarPreviewHost<Content>, context: Context) {
        host.rootView = content
        host.hotRects = hotRects
    }
}

private final class StarPreviewHost<Content: View>: NSHostingView<Content> {
    var hotRects: [CGRect] = []

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard hotRects.contains(where: { $0.contains(local) }) else { return nil }
        let hit = super.hitTest(point)
        if hit == nil || hit === self { return nil }
        return hit
    }
}

private extension CGRect {
    var isFinite: Bool {
        origin.x.isFinite && origin.y.isFinite && width.isFinite && height.isFinite
    }
}
