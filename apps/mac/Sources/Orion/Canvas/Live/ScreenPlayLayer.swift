import CoreGraphics
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// The header row above a screen or flow card, and which of its pieces fit.
struct PlacedFrameBar: Equatable {
    var rect: CGRect
    var layout: FrameBarLayout
}

/// Where a screen frame's header sits, in view points. The row is a constant size on screen.
enum ScreenPlayPlacement {
    /// The button's square, and the header's height.
    static let side = OrionSpacing.lg
    /// Between the button and the frame's top edge. A frame's name label uses the same gap.
    static let gap = OrionSpacing.xxs + 2
    /// A frame narrower than this on screen hides its header unless the card is selected.
    static let minimumFrameWidth = FrameBarLayout.minimumScreenWidth

    /// The header above the frame, or nil when it would be hidden or off the board.
    static func bar(
        forScreen box: CGRect, in viewSize: CGSize, zoom: Double = 1,
        hovered: Bool = false, selected: Bool = false, clearance: CGFloat = .infinity
    ) -> PlacedFrameBar? {
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height >= side else { return nil }
        let visible = box.intersection(CGRect(origin: .zero, size: viewSize))
        let screenWidth = visible.isNull ? 0 : visible.width
        let layout = FrameBarLayout.decide(
            screenWidth: screenWidth, zoom: zoom, hovered: hovered, selected: selected, clearance: clearance)
        guard !layout.hidden else { return nil }
        let rect = CGRect(x: box.minX, y: box.minY - gap - side, width: box.width, height: side)
        guard rect.intersects(CGRect(origin: .zero, size: viewSize)) else { return nil }
        return PlacedFrameBar(rect: rect, layout: layout)
    }

    /// The button's rectangle above the frame's top-right corner, or nil when the header is hidden
    /// or the button would be off the board's view.
    static func frame(
        forScreen box: CGRect, in viewSize: CGSize, zoom: Double = 1,
        hovered: Bool = false, selected: Bool = false, clearance: CGFloat = .infinity
    ) -> CGRect? {
        guard let bar = bar(forScreen: box, in: viewSize, zoom: zoom, hovered: hovered, selected: selected, clearance: clearance) else {
            return nil
        }
        let button = CGRect(x: bar.rect.maxX - side, y: bar.rect.minY, width: side, height: side)
        guard button.maxX > 0, button.maxY > 0, button.minX < viewSize.width, button.minY < viewSize.height else { return nil }
        return button
    }

    /// The screen's name, on the play button's row: from the frame's left edge to just short of
    /// the buttons (play, and ‹ while there's a screen to go back to). In view points; nil when the
    /// frame is too small on screen for a readable name.
    static func nameFrame(forScreen box: CGRect, buttons: Int = 1) -> CGRect? {
        let count = CGFloat(max(1, buttons))
        let width = box.width - count * side - gap - (count - 1) * OrionSpacing.xxs
        guard box.width.isFinite, width >= minimumFrameWidth else { return nil }
        return CGRect(x: box.minX, y: box.minY - gap - side, width: width, height: side)
    }

    /// The ‹ button, just left of the play button on the same row.
    static func backFrame(besidePlay play: CGRect) -> CGRect {
        play.offsetBy(dx: -(side + OrionSpacing.xxs), dy: 0)
    }

    /// A design screen's name from the project's screens ("ds-<id>" on the board).
    static func designName(boardScreenID: String, screens: [StreamScreen]) -> String? {
        let prefix = "ds-"
        guard boardScreenID.hasPrefix(prefix) else { return nil }
        let id = boardScreenID.dropFirst(prefix.count).lowercased()
        let name = screens.first { $0.id.lowercased() == id }?.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name?.isEmpty == false ? name : nil
    }

    static func label(for state: ScreenPlayState) -> String {
        switch state {
        case .play: "Use it"
        case .stop: "Stop using it"
        }
    }
}

/// The name, ‹, Edit and ▶ above every screen frame. The row keeps its height at every zoom and
/// drops the Edit label, then the name, when the frame is narrow.
/// Play wakes a sleeping screen straight into use-it mode; stop returns an awake one to tweaking.
/// Edit opens tweak mode. Double-click on the frame uses the screen.
struct ScreenPlayLayer: View {
    let store: BoardStore
    let live: LiveScreenHost
    /// The project's design screens, for their names.
    var screens: [StreamScreen] = []

    private func name(of element: BoardElement) -> String? {
        if let own = element.name?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty { return own }
        return BoardFactory.screenID(fromLink: element.link)
            .flatMap { ScreenPlayPlacement.designName(boardScreenID: $0, screens: screens) }
    }

    var body: some View {
        let boxes = FrameBars.viewBoxes(in: store)
        ZStack {
            ForEach(screenElements, id: \.id) { element in
                let box = store.camera.toView(BoardGeometry.box(of: element))
                let clearance = FrameBarLayout.clearanceAbove(box, among: boxes)
                if let bar = ScreenPlayPlacement.bar(
                    forScreen: box, in: store.viewSize, zoom: store.camera.zoom,
                    hovered: store.hoveredElementID == element.id,
                    selected: store.selection.contains(element.id), clearance: clearance
                ) {
                    ScreenFrameHeader(
                        name: name(of: element),
                        playState: live.playState(of: element.id),
                        canGoBack: live.canGoBack(element.id),
                        layout: bar.layout,
                        onPlay: { live.togglePlay(element.id) },
                        onBack: { live.back(element.id) },
                        onEdit: { live.edit(element.id) }
                    )
                    .frame(width: bar.rect.width, height: bar.rect.height)
                    .position(x: bar.rect.midX, y: bar.rect.midY)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var screenElements: [BoardElement] {
        store.elements.filter {
            $0.kind == .embeddable && !$0.isDeleted && BoardFactory.screenID(fromLink: $0.link) != nil
        }
    }
}

/// The row above one screen frame: its name, then ‹, Edit and ▶. Narrow frames drop the Edit
/// label, then the name.
struct ScreenFrameHeader: View {
    let name: String?
    let playState: ScreenPlayState
    let canGoBack: Bool
    let layout: FrameBarLayout
    let onPlay: () -> Void
    let onBack: () -> Void
    let onEdit: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            if let name, !name.isEmpty {
                Text(name)
                    .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            if layout.showsControls {
                HStack(spacing: OrionSpacing.xxs) {
                    if canGoBack { ScreenBackButton(action: onBack) }
                    ScreenEditButton(showsLabel: layout.density == .full, action: onEdit)
                    ScreenPlayButton(state: playState, action: onPlay)
                }
                .fixedSize()
            }
        }
    }
}

/// View boxes of every screen and flow card, for deciding whether a header would cover the one above it.
@MainActor
enum FrameBars {
    static func viewBoxes(in store: BoardStore) -> [CGRect] {
        store.elements.compactMap { element in
            guard !element.isDeleted, element.kind == .embeddable else { return nil }
            return store.camera.toView(BoardGeometry.box(of: element))
        }
    }
}

/// Edit: icon and label when the row has room, otherwise just the icon. Opens tweak mode.
struct ScreenEditButton: View {
    var showsLabel: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: OrionSpacing.xxs) {
                OrionIconView(.pencil)
                if showsLabel {
                    Text("Edit")
                        .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme).opacity(hovering ? 1 : 0.7))
            .padding(.horizontal, showsLabel ? OrionSpacing.xs : 0)
            .frame(minWidth: ScreenPlayPlacement.side, minHeight: ScreenPlayPlacement.side)
            .background(
                OrionColorRole.surfaceStrong.resolve(in: scheme).opacity(hovering ? 1 : 0),
                in: .rect(cornerRadius: OrionRadius.small))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Edit")
        .accessibilityLabel("Edit")
    }
}

struct ScreenPlayButton: View {
    let state: ScreenPlayState
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let label = ScreenPlayPlacement.label(for: state)
        Button(action: action) {
            OrionIconView(state == .play ? .play : .stop, weight: .fill)
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme).opacity(hovering ? 1 : 0.7))
                .frame(width: ScreenPlayPlacement.side, height: ScreenPlayPlacement.side)
                .background(
                    OrionColorRole.surfaceStrong.resolve(in: scheme).opacity(hovering ? 1 : 0),
                    in: .rect(cornerRadius: OrionRadius.small))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// ‹ on a playing screen's header row: back to the screen before.
struct ScreenBackButton: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            OrionIconView(.caretLeft, weight: .bold)
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme).opacity(hovering ? 1 : 0.7))
                .frame(width: ScreenPlayPlacement.side, height: ScreenPlayPlacement.side)
                .background(
                    OrionColorRole.surfaceStrong.resolve(in: scheme).opacity(hovering ? 1 : 0),
                    in: .rect(cornerRadius: OrionRadius.small))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Back")
        .accessibilityLabel("Back")
    }
}

/// "Loading…" on the playing card while the next screen is on its way. Waits a moment first,
/// so a hop that lands almost at once doesn't flash it.
struct PlayLoadingPill: View {
    @Environment(\.colorScheme) private var scheme
    @State private var shown = false

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            ProgressView().controlSize(.small)
            Text("Loading…")
                .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
        }
        .padding(.horizontal, OrionSpacing.md)
        .padding(.vertical, OrionSpacing.xs)
        .background(OrionColorRole.surfaceStrong.resolve(in: scheme), in: .capsule)
        .opacity(shown ? 1 : 0)
        .animation(.easeOut(duration: OrionMotion.quick), value: shown)
        .accessibilityLabel("Loading the next screen")
        .task {
            try? await Task.sleep(for: .milliseconds(200))
            shown = true
        }
    }
}

/// A bar along the top of the playing card, shown the moment a tap asks for another screen.
struct PlayProgressBar: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sliding = false

    var body: some View {
        let color = OrionColorRole.accent.resolve(in: scheme)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                color.opacity(0.28)
                color.frame(width: reduceMotion ? geo.size.width : max(OrionSpacing.lg, geo.size.width * 0.34))
                    .offset(x: reduceMotion ? 0 : (sliding ? geo.size.width * 0.66 : 0))
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityLabel("Loading the next screen")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: OrionMotion.expressive * 3).repeatForever(autoreverses: true)) {
                sliding = true
            }
        }
    }
}
