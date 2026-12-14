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
        ZStack {
            ForEach(screenElements, id: \.id) { element in
                let box = store.camera.toView(BoardGeometry.box(of: element))
                if let rect = ScreenPlayPlacement.frame(forScreen: box, in: store.viewSize) {
                    let header = CGRect(x: box.minX, y: rect.minY, width: box.width, height: rect.height)
                    ScreenFrameHeader(
                        name: name(of: element),
                        playState: live.playState(of: element.id),
                        canGoBack: live.canGoBack(element.id),
                        onPlay: { live.togglePlay(element.id) },
                        onBack: { live.back(element.id) },
                        onEdit: { live.edit(element.id) }
                    )
                    .frame(width: header.width, height: header.height)
                    .position(x: header.midX, y: header.midY)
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
    let onPlay: () -> Void
    let onBack: () -> Void
    let onEdit: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(editLabel: true, showsName: true)
            row(editLabel: false, showsName: true)
            row(editLabel: false, showsName: false)
        }
    }

    private func row(editLabel: Bool, showsName: Bool) -> some View {
        HStack(spacing: OrionSpacing.xs) {
            if showsName, let name, !name.isEmpty {
                Text(name)
                    .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
            HStack(spacing: OrionSpacing.xxs) {
                if canGoBack { ScreenBackButton(action: onBack) }
                ScreenEditButton(showsLabel: editLabel, action: onEdit)
                ScreenPlayButton(state: playState, action: onPlay)
            }
            .fixedSize()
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
