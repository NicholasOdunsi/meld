import AppKit
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The folded content of a GitHub flow card. The card last played (or the Star's first flow) runs
/// the live site at the shown page's sample path. The others show a cached picture of that page.
/// A small address bar shows the page's path, "on <page>", and Refresh map.
struct FlowCardSiteContent: View {
    let element: BoardElement
    let flow: PrototypeFlow
    /// The page the folded card shows. The layer resolves `orionFlowShown` (nil = the start page).
    let node: PrototypeFlow.Node
    let starID: String
    let isPlaying: Bool
    let viewSize: CGSize
    let zoom: Double
    let frame: FrameModel

    @State private var pathRequest: CanvasLivePreview.PathRequest?
    @Environment(\.colorScheme) private var scheme

    private var session: SiteFlowSession { .shared }
    private var snapshots: SiteSnapshots { .shared }
    private var barHeight: CGFloat { OrionSpacing.xl }

    private var nodes: [PrototypeFlow.Node] { flow.main + flow.side.map(\.node) }
    private var shown: PrototypeFlow.Node? { node }
    private var samplePath: String { shown?.samplePath ?? "/" }
    private var previewURL: URL? { frame.buildPreview.runningURL(for: starID) }

    private var siteFlowIDs: [String] {
        let star = starID.lowercased()
        return frame.visibleStream?.flows
            .filter { $0.kind == .site && $0.starID?.lowercased() == star }
            .map(\.id) ?? []
    }

    private var isLive: Bool {
        previewURL != nil && session.liveFlowID(starID: starID, siteFlowIDs: siteFlowIDs) == flow.id.lowercased()
    }

    private var displayPath: String { isLive ? session.path(starID: starID) ?? samplePath : samplePath }

    private var pageName: String? {
        guard isLive else { return shown?.name }
        let route = SiteRouteMatcher.match(path: displayPath, routes: nodes.map(\.key))
        return nodes.first { $0.key == route }?.name
    }

    private var pageSize: CGSize {
        CGSize(width: viewSize.width, height: max(viewSize.height - barHeight, 0))
    }

    private var tooSmall: Bool { starPreviewHidesPage(CGRect(origin: .zero, size: viewSize)) }

    var body: some View {
        Group {
            if tooSmall {
                Text(shown?.name ?? flow.name)
                    .font(OrionFont.ui(size: 13, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .frame(width: viewSize.width, height: viewSize.height)
            } else {
                VStack(spacing: 0) {
                    addressBar
                    page.frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
                }
            }
        }
        .frame(width: viewSize.width, height: viewSize.height, alignment: .topLeading)
        .clipShape(.rect(cornerRadius: OrionRadius.small))
        .onChange(of: isPlaying, initial: true) { _, playing in
            if playing { session.markPlayed(flowID: flow.id, starID: starID) }
        }
        .onChange(of: node.key) { _, _ in
            // A node clicked in the full flow: move the live page there.
            pathRequest = CanvasLivePreview.PathRequest(path: samplePath)
        }
        .task(id: isPlaying) {
            // ▶ while the site isn't running starts it, the same way the Star area does.
            guard isPlaying, previewURL == nil else { return }
            _ = await frame.buildPreview.start(starID)
        }
        .task(id: snapshotKey) {
            guard !isLive, let base = previewURL else { return }
            await snapshots.load(starID: starID, base: base, path: samplePath)
        }
    }

    private var snapshotKey: String {
        [flow.id, samplePath, previewURL?.absoluteString ?? "", isLive ? "live" : "still"].joined(separator: "|")
    }

    @ViewBuilder
    private var page: some View {
        if isLive, let base = previewURL {
            let scale = max(CGFloat(zoom), 0.01)
            CanvasLivePreview(
                url: base, editing: false, textEditable: false, resizable: false, circle: nil,
                initialPath: samplePath, pathRequest: pathRequest,
                onPath: { path in session.notePath(path, starID: starID) }
            ) { _ in }
                .frame(width: pageSize.width / scale, height: pageSize.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: pageSize.width, height: pageSize.height, alignment: .topLeading)
                .clipped()
                .allowsHitTesting(isPlaying)
                .id(base)
        } else if let image = snapshots.image(starID: starID, path: samplePath) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: pageSize.width, height: pageSize.height, alignment: .top)
                .clipped()
                .allowsHitTesting(false)
        } else {
            VStack(spacing: OrionSpacing.xxs) {
                Text(shown?.name ?? flow.name)
                    .font(OrionFont.ui(size: 15, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                Text(previewURL == nil ? "Press ▶ to open the site" : "Taking a picture…")
                    .font(OrionFont.ui(size: 13))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
            }
            .frame(width: pageSize.width, height: pageSize.height)
            .background(OrionColorRole.surface.resolve(in: scheme))
            .allowsHitTesting(false)
        }
    }

    private var addressBar: some View {
        HStack(spacing: OrionSpacing.xs) {
            OrionIconView(.globe)
            Text(displayPath)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            if let pageName {
                Text("on \(pageName)")
                    .lineLimit(1)
            }
            Spacer(minLength: OrionSpacing.xs)
            Button(action: refreshMap) {
                OrionIconView(.arrowClockwise)
                    .frame(width: barHeight, height: barHeight)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(frame.siteFlowMapper.phase(for: starID) != nil)
            .help("Refresh map")
            .accessibilityLabel("Refresh map")
        }
        .font(OrionFont.ui(size: OrionTextStyle.caption.size))
        .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
        .padding(.horizontal, OrionSpacing.xs)
        .frame(width: viewSize.width, height: barHeight)
        .background(WorkspaceChrome.surface(in: scheme))
    }

    private func refreshMap() {
        snapshots.forget(starID: starID)
        frame.siteFlowMapper.refresh(starID: starID, frame: frame)
    }
}
