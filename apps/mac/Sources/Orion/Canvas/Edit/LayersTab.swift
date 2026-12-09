import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Where a dragged row lands. The middle third is inside only when the target can have children.
enum LayerDropZone: Equatable, Sendable {
    case before
    case inside
    case after

    var position: String {
        switch self {
        case .before: "before"
        case .inside: "inside-end"
        case .after: "after"
        }
    }
}

enum LayerDrop {
    /// HTML void elements have no children. Everything else can, even when it is empty.
    static func allowsChildren(tag: String) -> Bool {
        !voidTags.contains(tag.lowercased())
    }

    /// `y` is the distance from the top of a row of `height`.
    /// Top third is before, bottom third is after, and the middle is inside when allowed.
    /// A target that cannot have children splits in half instead.
    static func zone(y: CGFloat, height: CGFloat, allowsChildren: Bool) -> LayerDropZone {
        guard height > 0, y.isFinite, height.isFinite else { return .before }
        let ratio = min(max(y / height, 0), 1)
        if !allowsChildren { return ratio < 0.5 ? .before : .after }
        if ratio < 1.0 / 3.0 { return .before }
        if ratio >= 2.0 / 3.0 { return .after }
        return .inside
    }

    private static let voidTags: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr",
    ]
}

/// The page as a tree. Hover outlines the element, click selects it, and a drag moves it.
struct LayersTab: View {
    let editor: PreviewEditor
    var onFocus: () -> Void = {}

    @State private var nodes: [LayerNode]
    @State private var collapsed: Set<[Int]> = []
    @State private var selectedPath: [Int]?
    @State private var metrics: [LayerRowMetric] = []
    @State private var cue: LayerCue?
    @State private var dragging: [Int]?
    @State private var dragArmed = false
    @State private var moving = false
    /// True while a row click is selecting that path, so the pick it causes does not clear the highlight.
    @State private var owningSelection = false
    @State private var contentHeight: CGFloat = 0
    @State private var refreshTask: Task<Void, Never>?

    init(editor: PreviewEditor, seed: [LayerNode] = [], onFocus: @escaping () -> Void = {}) {
        self.editor = editor
        self.onFocus = onFocus
        _nodes = State(initialValue: seed)
        _selectedPath = State(initialValue: seed.first?.path)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(visible, id: \.path) { node in
                    LayerRow(
                        node: node,
                        selected: node.path == selectedPath,
                        drop: cue?.path == node.path ? cue?.zone : nil,
                        collapsed: collapsed.contains(node.path),
                        onToggle: { toggle(node.path) },
                        onSelect: { choose(node.path) }
                    ) { hovering in
                        hover(node.path, hovering)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .coordinateSpace(.named(LayerSpace.name))
            .simultaneousGesture(drag)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .frame(height: listedHeight)
        .onPreferenceChange(LayerRowMetricsKey.self) { metrics = $0 }
        .onChange(of: editor.pageEvent) { _, _ in scheduleRefresh() }
        .onChange(of: editor.writeEvent) { _, _ in Task { await reload() } }
        .task { await reload() }
        .onDisappear {
            refreshTask?.cancel()
            Task { await PreviewPageRegistry.current?.highlightPath(nil) }
        }
        .accessibilityLabel("Layers")
    }

    private var visible: [LayerNode] {
        LayerTree.visible(nodes, collapsed: collapsed)
    }

    private var listedHeight: CGFloat {
        let cap = OrionSpacing.xxl * 8
        let estimated = CGFloat(max(visible.count, 1)) * (OrionSpacing.xl + OrionSpacing.xxs)
        let content = contentHeight > 0 ? contentHeight : estimated
        return min(max(content, OrionSpacing.xl), cap)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: OrionSpacing.xxs, coordinateSpace: .named(LayerSpace.name))
            .onChanged { value in
                if !dragArmed {
                    dragArmed = true
                    dragging = metrics.first { $0.rect.contains(value.startLocation) }?.path
                }
                guard let dragging else {
                    cue = nil
                    return
                }
                guard let row = metrics.first(where: { $0.rect.contains(value.location) && $0.path != dragging }) else {
                    cue = nil
                    return
                }
                let zone = LayerDrop.zone(
                    y: value.location.y - row.rect.minY,
                    height: row.rect.height,
                    allowsChildren: LayerDrop.allowsChildren(tag: row.tag)
                )
                cue = LayerCue(path: row.path, zone: zone)
            }
            .onEnded { _ in
                let dragged = dragging
                let landing = cue
                dragArmed = false
                dragging = nil
                cue = nil
                guard let dragged, let landing else { return }
                selectedPath = dragged
                onFocus()
                Task { await relocate(dragged, to: landing) }
            }
    }

    private func choose(_ path: [Int]) {
        selectedPath = path
        onFocus()
        owningSelection = true
        Task {
            defer { owningSelection = false }
            guard let page = PreviewPageRegistry.current else { return }
            let selected = await page.selectPath(path)
            if !selected { selectedPath = nil }
        }
    }

    private func hover(_ path: [Int], _ hovering: Bool) {
        guard dragging == nil else { return }
        Task {
            guard let page = PreviewPageRegistry.current else { return }
            await page.highlightPath(hovering ? path : nil)
        }
    }

    private func toggle(_ path: [Int]) {
        if collapsed.contains(path) { collapsed.remove(path) } else { collapsed.insert(path) }
    }

    /// The drop target is selected only long enough to read its source. The dragged row is
    /// selected again so the move uses that element, then the page reselects it after the write.
    private func relocate(_ path: [Int], to landing: LayerCue) async {
        moving = true
        defer { moving = false }
        guard let target = await editor.source(forPath: landing.path) else { return }
        guard await editor.source(forPath: path) != nil else { return }
        await editor.handle(.move(target: target, position: landing.zone.position))
        await reload()
    }

    private func scheduleRefresh() {
        // Captured now: a row click and a drag both post picked, and that pick belongs to the row
        // already highlighted. A pick from the page itself does not, so the highlight is dropped.
        let owned = owningSelection || moving
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            if !owned { selectedPath = nil }
            await reload()
        }
    }

    private func reload() async {
        guard let page = PreviewPageRegistry.current else { return }
        nodes = await page.tree()
    }
}

private enum LayerSpace {
    static let name = "orionLayerList"
}

private struct LayerCue: Equatable {
    let path: [Int]
    let zone: LayerDropZone
}

private struct LayerRowMetric: Equatable {
    let path: [Int]
    let tag: String
    let rect: CGRect
}

private struct LayerRowMetricsKey: PreferenceKey {
    static let defaultValue: [LayerRowMetric] = []
    static func reduce(value: inout [LayerRowMetric], nextValue: () -> [LayerRowMetric]) {
        value.append(contentsOf: nextValue())
    }
}

private struct LayerRow: View {
    let node: LayerNode
    let selected: Bool
    let drop: LayerDropZone?
    let collapsed: Bool
    let onToggle: () -> Void
    let onSelect: () -> Void
    let onHover: (Bool) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        HStack(spacing: OrionSpacing.xxs) {
            Color.clear
                .frame(width: CGFloat(node.depth) * OrionSpacing.sm)
                .accessibilityHidden(true)
            disclosure
            Text(node.tag)
                .font(OrionFont.ui(size: 12, weight: .semibold))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            Text(node.label)
                .font(OrionFont.ui(size: 13))
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, OrionSpacing.xs)
        .padding(.vertical, OrionSpacing.xxs)
        .background(fill, in: .rect(cornerRadius: OrionRadius.small))
        .overlay(alignment: .top) { mark(.before) }
        .overlay(alignment: .bottom) { mark(.after) }
        .overlay { insideMark }
        .contentShape(.rect)
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            hovered = hovering
            onHover(hovering)
        }
        .background { metrics }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(node.label.isEmpty ? node.tag : "\(node.tag), \(node.label)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var disclosure: some View {
        if node.children > 0 {
            Button(action: onToggle) {
                PixelIconView(collapsed ? .caretRight : .caretDown, weight: .regular)
                    .frame(width: OrionSpacing.md, height: OrionSpacing.md)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? "Expand" : "Collapse")
        } else {
            Color.clear
                .frame(width: OrionSpacing.md, height: OrionSpacing.md)
                .accessibilityHidden(true)
        }
    }

    private var fill: Color {
        if selected { return OrionColorRole.selection.resolve(in: scheme).opacity(0.18) }
        if hovered { return OrionColorRole.surfaceStrong.resolve(in: scheme) }
        return .clear
    }

    private var focus: Color { OrionColorRole.focus.resolve(in: scheme) }

    @ViewBuilder
    private func mark(_ zone: LayerDropZone) -> some View {
        if drop == zone, zone != .inside {
            Rectangle()
                .fill(focus)
                .frame(maxWidth: .infinity)
                .frame(height: OrionSize.focusBorder)
        }
    }

    @ViewBuilder
    private var insideMark: some View {
        if drop == .inside {
            RoundedRectangle(cornerRadius: OrionRadius.small)
                .strokeBorder(focus, lineWidth: OrionSize.focusBorder)
        }
    }

    private var metrics: some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: LayerRowMetricsKey.self,
                value: [LayerRowMetric(path: node.path, tag: node.tag, rect: geo.frame(in: .named(LayerSpace.name)))]
            )
        }
    }
}
