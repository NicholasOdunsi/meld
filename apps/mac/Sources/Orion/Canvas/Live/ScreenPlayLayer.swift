import CoreGraphics
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Where a screen frame's play button sits, in view points. It is the same size at every zoom.
enum ScreenPlayPlacement {
    /// The button's square.
    static let side = OrionSpacing.md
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

    static func label(for state: ScreenPlayState) -> String {
        switch state {
        case .play: "Use it"
        case .stop: "Stop using it"
        }
    }
}

/// The short name drawn above a screen frame's top-left corner, beside the play button.
enum ScreenLabel {
    /// Most characters a name keeps. A screen's name is a glance, not a sentence.
    static let maxCharacters = 24
    /// The label's 12 point semibold text, on average.
    private static let characterWidth: CGFloat = 7

    /// The name tidied and cut to fit the frame's width on screen, leaving the play button its room.
    /// Nil when it's empty or too little room is left to read.
    static func text(_ name: String, onScreenWidth width: CGFloat) -> String? {
        guard width.isFinite else { return nil }
        let words = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        let room = Int((width - ScreenPlayPlacement.side - OrionSpacing.xs) / characterWidth)
        let limit = min(maxCharacters, room)
        guard limit >= 4 else { return nil }
        guard words.count > limit else { return words }
        return String(words.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// A play button above the top-right corner of every screen frame, on the board's label row.
/// Play wakes a sleeping screen straight into use-it mode; stop returns an awake one to tweaking.
struct ScreenPlayLayer: View {
    let store: BoardStore
    let live: LiveScreenHost

    var body: some View {
        ZStack {
            ForEach(screens, id: \.id) { element in
                if let rect = ScreenPlayPlacement.frame(
                    forScreen: store.camera.toView(BoardGeometry.box(of: element)), in: store.viewSize) {
                    ScreenPlayButton(state: live.playState(of: element.id)) { live.togglePlay(element.id) }
                        .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var screens: [BoardElement] {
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
                .scaleEffect(0.75)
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
