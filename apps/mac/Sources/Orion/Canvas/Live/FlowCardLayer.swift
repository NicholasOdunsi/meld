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
}

/// Where a flow card's header row sits, in view points. It keeps its height at every zoom.
enum FlowCardPlacement {
    static let height = OrionSpacing.lg
    static let gap = ScreenPlayPlacement.gap
    /// A card narrower than this on screen has no room for its header, so it hides.
    static let minimumCardWidth = OrionSpacing.xxl * 3

    /// The header row above the card, as wide as the card, or nil when it wouldn't fit or is off the board's view.
    static func header(forCard box: CGRect, in viewSize: CGSize) -> CGRect? {
        guard box.width.isFinite, box.height.isFinite, box.width >= minimumCardWidth else { return nil }
        let rect = CGRect(x: box.minX, y: box.minY - gap - height, width: box.width, height: height)
        guard rect.maxX > 0, rect.maxY > 0, rect.minX < viewSize.width, rect.minY < viewSize.height else { return nil }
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
                                screenPicture: screenPicture,
                                onNode: { open(card, key: $0) }, onChip: { showSides(card, of: $0) })
                } else if card.flow.kind == .site, let node = card.flow.node(key: card.state.shown) {
                    FlowCardSiteContent(
                        element: card.element, flow: card.flow, node: node, starID: starID ?? "",
                        isPlaying: sitePlaying, viewSize: box.size, zoom: store.camera.zoom, frame: frame)
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                }
                if let header = FlowCardPlacement.header(forCard: box, in: store.viewSize) {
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

    /// A screen in the open map: fold onto it and start using it. An unbuilt design screen does nothing.
    private func open(_ card: Card, key: String) {
        if card.flow.kind == .design, card.flow.nodes.first(where: { $0.key == key })?.screenID == nil { return }
        store.edit { FlowCardShift.show(key, cardID: card.element.id, in: &$0, ids: store.ids) }
        if card.flow.kind == .design { live.playFromStart(card.element.id) }
    }
}

/// A flow card's header row: name, screen count, ‹ and ▶/■ while folded, and See full flow / Fold.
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
        HStack(spacing: OrionSpacing.xs) {
            Text(name)
                .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
                .lineLimit(1)
                .truncationMode(.tail)
            Text(FlowCardPlacement.countLabel(count))
                .font(OrionFont.ui(size: OrionTextStyle.caption.size))
                .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                .lineLimit(1)
            Spacer(minLength: OrionSpacing.xs)
            if !expanded && canPlay && canGoBack { ScreenBackButton(action: onBack) }
            if !expanded && canPlay { ScreenPlayButton(state: playState, action: onPlay) }
            Button(expanded ? "Fold" : "See full flow", action: onToggle)
                .buttonStyle(.borderless)
                .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
                .lineLimit(1)
        }
    }
}
