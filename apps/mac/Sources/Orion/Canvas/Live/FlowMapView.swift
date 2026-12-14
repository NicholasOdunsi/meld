import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// An open flow card: each screen's picture, the arrows between them with their labels, and "+N more"
/// chips. A single click selects a screen and leaves the map open. A double-click uses that screen,
/// the same as ▶. Edit, in the card header, opens the selected screen for tweaking. A chip shows
/// that node's side screens.
struct FlowMapView: View {
    let map: FlowMapLayout
    let flow: PrototypeFlow
    /// The card's top-left corner, in view points.
    let origin: CGPoint
    let zoom: Double
    /// A sleeping screen's picture, by board screen id and size on the board.
    let screenPicture: (String, CGSize) -> SleepingScreen
    /// The node the card is editing. Drawn with the selection colour.
    var selectedKey: String?
    let onSelect: (String) -> Void
    let onOpen: (String) -> Void
    let onChip: (String) -> Void
    @Environment(\.colorScheme) private var scheme

    /// Side lines are dashed 5 on, 5 off.
    private static let sideDash: [CGFloat] = [5, 5]
    /// Side lines are the secondary text colour at this opacity.
    private static let sideOpacity = 0.45

    var body: some View {
        let captionFont = OrionFont.ui(size: OrionTextStyle.caption.size)
        let nameFont = OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold)
        ZStack {
            Canvas(rendersAsynchronously: false) { context, _ in
                draw(in: &context, captionFont: captionFont, nameFont: nameFont)
            }
            .allowsHitTesting(false)
            ForEach(map.nodes, id: \.key) { node in
                let rect = view(node.rect)
                Color.clear
                    .contentShape(.rect)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                    .onTapGesture(count: 2) { onOpen(node.key) }
                    .onTapGesture { onSelect(node.key) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(name(of: node.key))
            }
            ForEach(map.chips, id: \.from) { chip in
                let rect = view(chip.rect)
                Button { onChip(chip.from) } label: {
                    Text(chip.title)
                        .font(nameFont)
                        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                        .padding(.horizontal, OrionSpacing.sm)
                        .padding(.vertical, OrionSpacing.xxs)
                        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .position(x: rect.midX, y: rect.midY)
            }
        }
    }

    private func name(of key: String) -> String {
        flow.nodes.first { $0.key == key }?.name ?? key
    }

    private func view(_ rect: CGRect) -> CGRect {
        CGRect(x: origin.x + rect.minX * zoom, y: origin.y + rect.minY * zoom,
               width: rect.width * zoom, height: rect.height * zoom)
    }

    private func view(_ point: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x * zoom, y: origin.y + point.y * zoom)
    }

    private func draw(in context: inout GraphicsContext, captionFont: Font, nameFont: Font) {
        let accent = OrionColorRole.accent.resolve(in: scheme)
        let sideColour = OrionColorRole.textSecondary.resolve(in: scheme).opacity(Self.sideOpacity)
        let labels = FlowMapLayout.showsLabels(atZoom: zoom)

        for node in map.nodes {
            let rect = view(node.rect)
            let shape = Path(roundedRect: rect, cornerRadius: OrionRadius.small)
            let item = flow.nodes.first { $0.key == node.key }
            if let item, let board = PrototypeFlow.boardScreenID(for: item),
               let image = screenPicture(board, node.rect.size).image {
                context.drawLayer { layer in
                    layer.clip(to: shape)
                    layer.draw(Image(nsImage: image), in: rect)
                }
            } else {
                context.fill(shape, with: .color(OrionColorRole.surfaceStrong.resolve(in: scheme)))
                let caption = flow.kind == .site ? (item?.name ?? node.key) : "Not built"
                context.draw(Text(caption).font(captionFont).foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme)),
                             at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
            }
            context.stroke(shape, with: .color(OrionColorRole.border.resolve(in: scheme)), lineWidth: OrionSize.border)
            if node.key == selectedKey {
                context.stroke(shape, with: .color(OrionColorRole.selection.resolve(in: scheme)), lineWidth: OrionSize.focusBorder)
            }
            if labels, let item {
                context.draw(Text(item.name).font(nameFont).foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme)),
                             at: CGPoint(x: rect.minX, y: rect.minY - OrionSpacing.xxs), anchor: .bottomLeading)
            }
        }

        for edge in map.edges {
            let start = view(edge.start)
            let end = view(edge.end)
            var path = Path()
            path.move(to: start)
            if let c1 = edge.control1, let c2 = edge.control2 {
                path.addCurve(to: end, control1: view(c1), control2: view(c2))
            } else {
                path.addLine(to: end)
            }
            if edge.isSide {
                context.stroke(path, with: .color(sideColour),
                               style: StrokeStyle(lineWidth: OrionSize.focusBorder, dash: Self.sideDash))
            } else {
                context.stroke(path, with: .color(accent), lineWidth: OrionSize.focusBorder)
                let from = edge.control2.map(view) ?? start
                context.stroke(arrowhead(at: end, from: from), with: .color(accent),
                               style: StrokeStyle(lineWidth: OrionSize.focusBorder, lineCap: .round, lineJoin: .round))
            }
        }

        guard labels else { return }
        for edge in map.edges where !edge.label.isEmpty {
            let text = context.resolve(Text(edge.label).font(captionFont)
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme)))
            let size = text.measure(in: CGSize(width: OrionSize.contentWidth, height: OrionSpacing.xl))
            let point = view(edge.labelPoint)
            let pill = CGRect(x: point.x - size.width / 2 - OrionSpacing.xs, y: point.y - size.height / 2 - OrionSpacing.xxs,
                              width: size.width + 2 * OrionSpacing.xs, height: size.height + 2 * OrionSpacing.xxs)
            let shape = Path(roundedRect: pill, cornerRadius: OrionRadius.pill)
            context.fill(shape, with: .color(OrionColorRole.canvas.resolve(in: scheme)))
            context.stroke(shape, with: .color(edge.isSide ? sideColour : accent), lineWidth: OrionSize.border)
            context.draw(text, at: point, anchor: .center)
        }
    }

    private func arrowhead(at tip: CGPoint, from previous: CGPoint) -> Path {
        let angle = atan2(Double(tip.y - previous.y), Double(tip.x - previous.x))
        let spread = Double.pi / 7
        let length = Double(OrionSpacing.xs)
        var path = Path()
        path.move(to: CGPoint(x: tip.x - length * cos(angle - spread), y: tip.y - length * sin(angle - spread)))
        path.addLine(to: tip)
        path.addLine(to: CGPoint(x: tip.x - length * cos(angle + spread), y: tip.y - length * sin(angle + spread)))
        return path
    }
}
