import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// One size frame's live page, in view points. `view` is the frame's true box scaled by the camera.
struct SizePreviewPlacement: Identifiable, Equatable {
    let elementID: String
    var id: String { elementID }
    let taskID: String
    let name: String
    let url: URL
    let view: CGRect
}

func sizePreviewScale(_ zoom: Double) -> CGFloat {
    max(CGFloat(zoom), 0.01)
}

/// The web view's layout size: the frame's on-screen box divided back out by the zoom.
func sizePreviewLayoutSize(_ view: CGRect, zoom: Double) -> CGSize {
    let scale = sizePreviewScale(zoom)
    return CGSize(width: view.width / scale, height: view.height / scale)
}

func sizePreviewPlacements(elements: [BoardElement], camera: BoardCamera, urls: [String: URL]) -> [SizePreviewPlacement] {
    var placements: [SizePreviewPlacement] = []
    for taskID in urls.keys.sorted() {
        guard let url = urls[taskID] else { continue }
        for element in PreviewSizes.existing(for: taskID, in: elements) {
            let view = camera.toView(BoardGeometry.box(of: element))
            guard view.origin.x.isFinite, view.origin.y.isFinite, view.width.isFinite, view.height.isFinite,
                  view.width >= 1, view.height >= 1, let name = element.name else { continue }
            placements.append(SizePreviewPlacement(
                elementID: element.id, taskID: taskID, name: name, url: url, view: view
            ))
        }
    }
    return placements
}

@MainActor
func sizePreviewURL(storedTaskID: String, frame: FrameModel) -> URL? {
    if let url = frame.buildPreview.runningURL(for: storedTaskID) { return url }
    guard let star = frame.visibleStream?.stars.first(where: { $0.id.lowercased() == storedTaskID.lowercased() }) else {
        return nil
    }
    return frame.buildPreview.runningURL(for: star.id)
}

@MainActor
func visibleSizePreviews(elements: [BoardElement], camera: BoardCamera, frame: FrameModel) -> [SizePreviewPlacement] {
    var urls: [String: URL] = [:]
    for element in elements where element.kind == .frame && !element.isDeleted {
        guard let taskID = element.customData?["orionPreviewOf"]?.stringValue, urls[taskID] == nil else { continue }
        if let url = sizePreviewURL(storedTaskID: taskID, frame: frame) { urls[taskID] = url }
    }
    return sizePreviewPlacements(elements: elements, camera: camera, urls: urls)
}

func sizesToggleHelp(previewRunning: Bool) -> String {
    previewRunning ? "Sizes" : "Start the preview first"
}

/// One edit adds the three frames and fits them on screen. The next edit takes those three away.
@MainActor
func togglePreviewSizes(of star: BoardElement, in store: BoardStore) {
    guard store.canEdit, let taskID = PreviewSizes.taskID(of: star.id) else { return }
    let present = PreviewSizes.existing(for: taskID, in: store.elements)
    if present.isEmpty {
        let added = PreviewSizes.frames(for: star, ids: store.ids)
        guard !added.isEmpty else { return }
        store.edit { $0.append(contentsOf: added) }
        guard let bounds = BoardGeometry.bounds(of: [star] + added) else { return }
        store.camera = BoardCamera.fitting(bounds, in: store.viewSize, maxZoom: 1)
    } else {
        let removing = Set(present.map(\.id))
        let makers = store.ids
        store.edit { BoardEditing.delete(removing, in: &$0, ids: makers) }
    }
}

/// The same running preview, laid out at each size frame's true width and height, then scaled by zoom.
struct SizesLayer: View {
    let store: BoardStore
    let frame: FrameModel

    var body: some View {
        let placements = visibleSizePreviews(elements: store.elements, camera: store.camera, frame: frame)
        ZStack(alignment: .topLeading) {
            ForEach(placements) { placement in
                SizeFramePreview(placement: placement, store: store, frame: frame)
                    .offset(x: placement.view.minX, y: placement.view.minY)
            }
        }
    }
}

struct SizesToggleButton: View {
    let on: Bool
    let enabled: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Text("Sizes")
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle((on ? OrionColorRole.accent : OrionColorRole.textSecondary).resolve(in: scheme))
                .frame(height: starPreviewHeaderHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(sizesToggleHelp(previewRunning: enabled))
        .accessibilityLabel("Sizes")
        .accessibilityAddTraits(on ? .isSelected : [])
        .background {
            if !enabled {
                Color.clear
                    .contentShape(.rect)
                    .help(sizesToggleHelp(previewRunning: false))
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct SizeFramePreview: View {
    let placement: SizePreviewPlacement
    let store: BoardStore
    let frame: FrameModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let zoom = store.camera.zoom
        let scale = sizePreviewScale(zoom)
        let layout = sizePreviewLayoutSize(placement.view, zoom: zoom)
        let editor = frame.previewEditor
        let editing = editor.starID?.lowercased() == placement.taskID.lowercased()
        let fields = editing && editor.starID.flatMap(frame.previewEditLockReason) == nil ? editor.selection?.fields : nil
        let interactive = store.tool == .select
        CanvasLivePreview(
            url: placement.url,
            editing: editing,
            textEditable: fields?["text"]?.editable == true,
            resizable: fields?["width"]?.editable == true && fields?["height"]?.editable == true,
            circle: CanvasLivePreview.CircleAnchor(
                elementID: placement.elementID,
                taskID: placement.taskID,
                closesStarPreview: false,
                frame: placement.view,
                cssZoom: zoom,
                snapshotScale: zoom,
                active: true
            )
        ) { message in
            guard let starID = editor.starID,
                  starID.lowercased() == placement.taskID.lowercased(),
                  frame.buildPreview.runningURL(for: starID) == placement.url else { return }
            editor.receive(message)
        }
        .frame(width: layout.width, height: layout.height)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: placement.view.width, height: placement.view.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: OrionRadius.medium))
        .overlay {
            RoundedRectangle(cornerRadius: OrionRadius.medium)
                .strokeBorder(OrionColorRole.border.resolve(in: scheme), lineWidth: OrionSize.border)
                .allowsHitTesting(false)
        }
        .allowsHitTesting(interactive)
        .id(placement.elementID + "\n" + placement.url.absoluteString)
    }
}
