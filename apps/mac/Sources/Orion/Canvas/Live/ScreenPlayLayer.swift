import CoreGraphics
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Where a screen frame's play button sits, in view points. It is the same size at every zoom.
enum ScreenPlayPlacement {
    /// The button's square.
    static let side = OrionSpacing.lg
    /// Between the button and the frame's top edge. A frame's name label uses the same gap.
    static let gap = OrionSpacing.xxs + 2
    /// A frame narrower than this on screen has no room for the button, so it hides.
    static let minimumFrameWidth = OrionSpacing.xxl

    /// The button's rectangle above the frame's top-right corner, or nil when the frame is too small
    /// on screen to fit it, or the button would be off the board's view.
    static func frame(forScreen box: CGRect, in viewSize: CGSize) -> CGRect? {
        guard box.width.isFinite, box.height.isFinite, box.width >= minimumFrameWidth, box.height >= side else { return nil }
        let button = CGRect(x: box.maxX - side, y: box.minY - gap - side, width: side, height: side)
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

/// A play button above the top-right corner of every screen frame, with the screen's name on the
/// same row to its left.
/// Play wakes a sleeping screen straight into use-it mode; stop returns an awake one to tweaking.
struct ScreenPlayLayer: View {
    let store: BoardStore
    let live: LiveScreenHost
    /// The project's design screens, for their names.
    var screens: [StreamScreen] = []
    @Environment(\.colorScheme) private var scheme

    private func name(of element: BoardElement) -> String? {
        if let own = element.name?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty { return own }
        return BoardFactory.screenID(fromLink: element.link)
            .flatMap { ScreenPlayPlacement.designName(boardScreenID: $0, screens: screens) }
    }

    var body: some View {
        ZStack {
            ForEach(screenElements, id: \.id) { element in
                let box = store.camera.toView(BoardGeometry.box(of: element))
                if let rect = ScreenPlayPlacement.frame(forScreen: box, in: store.viewSize) {
                    let canGoBack = live.canGoBack(element.id)
                    if let name = name(of: element),
                       let label = ScreenPlayPlacement.nameFrame(forScreen: box, buttons: canGoBack ? 2 : 1) {
                        Text(name)
                            .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                            .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(width: label.width, height: label.height, alignment: .leading)
                            .position(x: label.midX, y: label.midY)
                            .allowsHitTesting(false)
                    }
                    if canGoBack {
                        let back = ScreenPlayPlacement.backFrame(besidePlay: rect)
                        ScreenBackButton { live.back(element.id) }
                            .position(x: back.midX, y: back.midY)
                    }
                    ScreenPlayButton(state: live.playState(of: element.id)) { live.togglePlay(element.id) }
                        .position(x: rect.midX, y: rect.midY)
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
