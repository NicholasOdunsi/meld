import CoreGraphics
import OrionAppCore
import OrionDesignSystem
import SwiftUI

/// Reading flow cards against the project's flows.
enum FlowCards {
    /// The flow a card stands for, with its screens as they are now. Nil when the flow isn't in the stream.
    static func flow(for element: BoardElement, flows: [StreamFlow], screens: [StreamScreen]) -> PrototypeFlow? {
        guard let state = FlowCardState(element: element),
              let flow = flows.first(where: { $0.id == state.flowID }) else { return nil }
        return PrototypeFlow.make(flow: flow, screens: screens)
    }

    /// The board screen id ("ds-<id>") a folded design card shows. Nil while open, for site cards, or when
    /// that screen isn't built.
    static func shownBoardScreenID(of element: BoardElement, flows: [StreamFlow], screens: [StreamScreen]) -> String? {
        guard let state = FlowCardState(element: element), !state.expanded,
              let flow = flow(for: element, flows: flows, screens: screens), flow.kind == .design,
              let node = flow.node(key: state.shown) else { return nil }
        return PrototypeFlow.boardScreenID(for: node)
    }

    /// The full map of a card, at its folded size.
    static func map(for element: BoardElement, flow: PrototypeFlow) -> FlowMapLayout? {
        guard let state = FlowCardState(element: element) else { return nil }
        return FlowMapLayout.layout(flow: flow, openSides: Set(state.openSides), frameSize: state.foldedSize)
    }

    /// The design screen id (the part after `ds-`) an open map offers at `scene`.
    /// The node under the point wins. Empty map uses the screen the card has selected
    /// (`shown`, or the start when nothing has been picked). A folded card returns nil.
    static func designScreenID(of element: BoardElement, at scene: CGPoint, flows: [StreamFlow], screens: [StreamScreen]) -> String? {
        guard let state = FlowCardState(element: element), state.expanded,
              let flow = flow(for: element, flows: flows, screens: screens), flow.kind == .design,
              let map = map(for: element, flow: flow) else { return nil }
        let local = CGPoint(x: scene.x - element.x, y: scene.y - element.y)
        if let hit = map.nodes.first(where: { $0.rect.contains(local) }) {
            guard let node = flow.nodes.first(where: { $0.key == hit.key }),
                  let board = PrototypeFlow.boardScreenID(for: node), board.hasPrefix("ds-") else { return nil }
            return String(board.dropFirst(3))
        }
        guard let node = flow.node(key: state.shown),
              let board = PrototypeFlow.boardScreenID(for: node), board.hasPrefix("ds-") else { return nil }
        return String(board.dropFirst(3))
    }
}

/// A click on a design screen inside an open map. The map stays open and that screen becomes
/// the one the card shows. A double-click also opens it for tweaking; a later click follows.
enum FlowMapEditing {
    @MainActor
    static func select(_ key: String, cardID: String, flow: PrototypeFlow, tweak: Bool, store: BoardStore, live: LiveScreenHost) {
        guard flow.kind == .design,
              let node = flow.nodes.first(where: { $0.key == key }), node.screenID != nil else { return }
        store.edit { FlowCardShift.choose(key, cardID: cardID, in: &$0, ids: store.ids) }
        store.select([cardID])
        let alreadyTweaking = live.session?.elementID == cardID && live.session?.usingIt == false
        guard tweak || alreadyTweaking, let boardID = PrototypeFlow.boardScreenID(for: node) else { return }
        live.focus(cardID, on: boardID)
    }
}

/// Where a flow card's header row sits, in view points. It keeps its height at every zoom.
enum FlowCardPlacement {
    static let height = OrionSpacing.lg
    static let gap = ScreenPlayPlacement.gap
    /// A card narrower than this on screen has no room for its header, so it hides. The same as a
    /// screen frame's ▶, so a flow card can be played at every zoom a single screen can.
    static let minimumCardWidth = ScreenPlayPlacement.minimumFrameWidth
    /// An open map draws each screen's name just above it, so the header moves up one row more.
    static let mapNameRow = OrionSpacing.lg
    /// A header cut off by the board's edge stops this far inside it, clear of the board's border.
    static let edgeInset = OrionSpacing.lg

    /// The header row above the card, as wide as the part of the card that is on screen, or nil when
    /// it wouldn't fit or is off the board's view. Keeping it on screen keeps Fold in reach on a wide map.
    static func header(forCard box: CGRect, in viewSize: CGSize, expanded: Bool = false) -> CGRect? {
        guard box.width.isFinite, box.height.isFinite else { return nil }
        let minX = max(box.minX, edgeInset)
        let maxX = min(box.maxX, viewSize.width - edgeInset)
        guard maxX - minX >= minimumCardWidth else { return nil }
        let lift = gap + height + (expanded ? mapNameRow : 0)
        let rect = CGRect(x: minX, y: box.minY - lift, width: maxX - minX, height: height)
        guard rect.maxY > 0, rect.minY < viewSize.height else { return nil }
        return rect
    }

    static func countLabel(_ count: Int) -> String { count == 1 ? "1 screen" : "\(count) screens" }
}

/// Every flow card's header and, while a card is open, its full map. A folded design card shows its
/// screen through the board's sleeping picture and the live screen, like any screen frame. A folded
/// site card shows the live site or a cached picture.
struct FlowCardLayer: View {
    let store: BoardStore
    let live: LiveScreenHost
    var flows: [StreamFlow] = []
    var screens: [StreamScreen] = []
    /// A sleeping screen's picture, by board screen id and size. The same one the board draws with.
    let screenPicture: (String, CGSize) -> SleepingScreen
    let frame: FrameModel
    /// The site card in use for each Star, by element id. Design cards use `live` instead: Part 1
    /// never opens a live screen for a site card, and it doesn't remember a ▶ state for one.
    @State private var playingSite: [String: String] = [:]

    private struct Card {
        let element: BoardElement
        let state: FlowCardState
        let flow: PrototypeFlow
    }

    var body: some View {
        ZStack {
            ForEach(cards, id: \.element.id) { card in
                let box = store.camera.toView(BoardGeometry.box(of: card.element))
                let starID = flows.first(where: { $0.id == card.flow.id })?.starID
                let sitePlaying = starID.map { playingSite[$0.lowercased()] == card.element.id } ?? false
                if card.state.expanded, let map = FlowCards.map(for: card.element, flow: card.flow) {
                    FlowMapView(map: map, flow: card.flow, origin: box.origin, zoom: store.camera.zoom,
                                screenPicture: screenPicture, selectedKey: card.state.shown ?? card.flow.start?.key,
                                onSelect: { key in
                                    guard card.flow.kind == .design else { open(card, key: key); return }
                                    FlowMapEditing.select(key, cardID: card.element.id, flow: card.flow, tweak: false, store: store, live: live)
                                },
                                onOpen: { key in
                                    guard card.flow.kind == .design else { open(card, key: key); return }
                                    FlowMapEditing.select(key, cardID: card.element.id, flow: card.flow, tweak: true, store: store, live: live)
                                },
                                onChip: { showSides(card, of: $0) })
                } else if card.flow.kind == .site, let node = card.flow.node(key: card.state.shown) {
                    FlowCardSiteContent(
                        element: card.element, flow: card.flow, node: node, starID: starID ?? "",
                        isPlaying: sitePlaying, viewSize: box.size, zoom: store.camera.zoom, frame: frame)
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                }
                if let header = FlowCardPlacement.header(forCard: box, in: store.viewSize, expanded: card.state.expanded) {
                    FlowCardHeader(
                        name: card.flow.name, count: card.flow.screenCount, expanded: card.state.expanded,
                        canPlay: card.flow.kind == .design || (card.flow.kind == .site && starID != nil),
                        playState: card.flow.kind == .site ? (sitePlaying ? .stop : .play) : live.playState(of: card.element.id),
                        canGoBack: live.canGoBack(card.element.id),
                        onPlay: {
                            if card.flow.kind == .site, let starID {
                                toggleSitePlay(elementID: card.element.id, starID: starID)
                            } else {
                                live.togglePlay(card.element.id)
                            }
                        },
                        onBack: { live.back(card.element.id) },
                        onToggle: { toggle(card) })
                        .frame(width: header.width, height: header.height)
                        .position(x: header.midX, y: header.midY)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var cards: [Card] {
        store.elements.compactMap { element in
            guard !element.isDeleted, let state = FlowCardState(element: element),
                  let flow = FlowCards.flow(for: element, flows: flows, screens: screens) else { return nil }
            return Card(element: element, state: state, flow: flow)
        }
    }

    /// ▶/■ on a site card. It does not open a design screen; the folded content starts the site.
    private func toggleSitePlay(elementID: String, starID: String) {
        let key = starID.lowercased()
        if playingSite[key] == elementID {
            playingSite[key] = nil
        } else {
            playingSite[key] = elementID
        }
    }

    /// See full flow / Fold. Opening puts the card's live screen to sleep first.
    private func toggle(_ card: Card) {
        if card.state.expanded {
            store.edit { FlowCardShift.setExpanded(false, cardID: card.element.id, mapSize: .zero, in: &$0, ids: store.ids) }
            return
        }
        if live.session?.elementID == card.element.id { live.sleep() }
        let map = FlowMapLayout.layout(flow: card.flow, openSides: Set(card.state.openSides), frameSize: card.state.foldedSize)
        store.edit { FlowCardShift.setExpanded(true, cardID: card.element.id, mapSize: map.size, in: &$0, ids: store.ids) }
    }

    /// A "+N more" chip: shows that node's side screens.
    private func showSides(_ card: Card, of key: String) {
        guard !card.state.openSides.contains(key) else { return }
        let sides = card.state.openSides + [key]
        let map = FlowMapLayout.layout(flow: card.flow, openSides: Set(sides), frameSize: card.state.foldedSize)
        store.edit { FlowCardShift.setOpenSides(sides, cardID: card.element.id, mapSize: map.size, in: &$0, ids: store.ids) }
    }

    /// A site screen in the open map: fold onto it. Design screens stay in the map; see `FlowMapEditing`.
    private func open(_ card: Card, key: String) {
        if card.flow.kind == .design, card.flow.nodes.first(where: { $0.key == key })?.screenID == nil { return }
        store.edit { FlowCardShift.show(key, cardID: card.element.id, in: &$0, ids: store.ids) }
        if card.flow.kind == .design { live.playFromStart(card.element.id) }
    }
}

/// A flow card's header row: name, screen count, ‹ and ▶/■ while folded, and See full flow / Fold.
/// On a narrow card it drops the count, then turns See full flow / Fold into an icon, and finally
/// shortens the name, so ▶ and the map stay in reach at every zoom.
struct FlowCardHeader: View {
    let name: String
    let count: Int
    let expanded: Bool
    let canPlay: Bool
    let playState: ScreenPlayState
    let canGoBack: Bool
    let onPlay: () -> Void
    let onBack: () -> Void
    let onToggle: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showsCount: true, iconToggle: false)
            row(showsCount: false, iconToggle: false)
            row(showsCount: false, iconToggle: true)
            HStack(spacing: OrionSpacing.xs) {
                title.truncationMode(.tail)
                Spacer(minLength: 0)
                buttons(iconToggle: true)
            }
        }
    }

    private func row(showsCount: Bool, iconToggle: Bool) -> some View {
        HStack(spacing: OrionSpacing.xs) {
            title.fixedSize()
            if showsCount {
                Text(FlowCardPlacement.countLabel(count))
                    .font(OrionFont.ui(size: OrionTextStyle.caption.size))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: OrionSpacing.xs)
            buttons(iconToggle: iconToggle)
        }
    }

    private var title: some View {
        Text(name)
            .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
            .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            .lineLimit(1)
    }

    @ViewBuilder
    private func buttons(iconToggle: Bool) -> some View {
        HStack(spacing: OrionSpacing.xxs) {
            if !expanded && canPlay && canGoBack { ScreenBackButton(action: onBack) }
            if !expanded && canPlay { ScreenPlayButton(state: playState, action: onPlay) }
            if iconToggle {
                FlowMapToggleButton(expanded: expanded, action: onToggle)
            } else {
                Button(FlowCardHeader.toggleLabel(expanded: expanded), action: onToggle)
                    .buttonStyle(.borderless)
                    .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .fixedSize()
    }

    static func toggleLabel(expanded: Bool) -> String { expanded ? "Fold" : "See full flow" }
}

/// See full flow / Fold as an icon, for a card too narrow for the words. Hovering shows the words.
struct FlowMapToggleButton: View {
    let expanded: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let label = FlowCardHeader.toggleLabel(expanded: expanded)
        Button(action: action) {
            OrionIconView(expanded ? .arrowsInLineHorizontal : .arrowsOutLineHorizontal)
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
