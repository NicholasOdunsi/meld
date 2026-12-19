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

    /// The design screen id (the part after `ds-`) under a point. A folded card is the screen it
    /// shows. An open map is the node under the point, or the screen the card has selected when the
    /// point sits between nodes.
    static func designScreenID(of element: BoardElement, at scene: CGPoint,
                               flows: [StreamFlow], screens: [StreamScreen]) -> String? {
        let dot = CGRect(x: scene.x, y: scene.y, width: 1, height: 1)
        return circledScreens(of: element, in: dot, flows: flows, screens: screens).first?.id.lowercased()
    }

    /// Built design screens a circle covers, in map order. A folded card is the screen it shows.
    /// An open map is every screen node the circle overlaps. When it overlaps none, the card's
    /// selected screen, then the screen it shows (the start screen when nothing is selected).
    static func circledScreens(of element: BoardElement, in circle: CGRect,
                               flows: [StreamFlow], screens: [StreamScreen]) -> [StreamScreen] {
        let area = circle.standardized
        guard let state = FlowCardState(element: element),
              let flow = flow(for: element, flows: flows, screens: screens), flow.kind == .design else { return [] }
        if !state.expanded {
            guard overlaps(BoardGeometry.box(of: element), area),
                  let screen = chosen(state, flow: flow, screens: screens) else { return [] }
            return [screen]
        }
        guard let map = map(for: element, flow: flow) else { return [] }
        let origin = BoardGeometry.box(of: element).origin
        var found: [StreamScreen] = []
        var seen = Set<String>()
        var hitNode = false
        for box in map.nodes {
            let frame = box.rect.offsetBy(dx: origin.x, dy: origin.y)
            guard overlaps(frame, area) else { continue }
            hitNode = true
            guard let node = flow.nodes.first(where: { $0.key == box.key }),
                  let id = node.screenID, seen.insert(id.lowercased()).inserted,
                  let screen = built(id, in: screens) else { continue }
            found.append(screen)
        }
        if hitNode { return found }
        return chosen(state, flow: flow, screens: screens).map { [$0] } ?? []
    }

    /// A circled flow card becomes the design screens under the circle, named like a screen frame
    /// (`the screen “Name”`). Anything else is left as it was. At most five, same as `BoardCircle`.
    static func resolve(_ things: [CircledThing], in scene: CGRect, elements: [BoardElement],
                        flows: [StreamFlow], screens: [StreamScreen]) -> [CircledThing] {
        var result: [CircledThing] = []
        for thing in things {
            guard case .shape(let id) = thing.kind,
                  let element = elements.first(where: { $0.id == id && !$0.isDeleted }),
                  BoardFactory.flowID(fromLink: element.link) != nil else {
                result.append(thing)
                continue
            }
            let hits = circledScreens(of: element, in: scene, flows: flows, screens: screens)
            guard !hits.isEmpty else {
                result.append(thing)
                continue
            }
            for screen in hits {
                let name = screen.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = name.isEmpty ? screen.id : name
                result.append(CircledThing(
                    kind: .screen(id: "ds-" + screen.id.lowercased()),
                    description: "the screen \u{201C}\(title)\u{201D}"))
            }
        }
        return Array(result.prefix(5))
    }

    /// The screen the card has selected, or the start screen when that selection is missing.
    private static func chosen(_ state: FlowCardState, flow: PrototypeFlow, screens: [StreamScreen]) -> StreamScreen? {
        if let key = state.shown,
           let node = flow.nodes.first(where: { $0.key == key }),
           let id = node.screenID, let screen = built(id, in: screens) {
            return screen
        }
        guard let node = flow.node(key: state.shown), let id = node.screenID else { return nil }
        return built(id, in: screens)
    }

    private static func built(_ id: String, in screens: [StreamScreen]) -> StreamScreen? {
        screens.first { $0.id.caseInsensitiveCompare(id) == .orderedSame && $0.state == .built }
    }

    private static func overlaps(_ bounds: CGRect, _ area: CGRect) -> Bool {
        let width = min(bounds.maxX, area.maxX) - max(bounds.minX, area.minX)
        let height = min(bounds.maxY, area.maxY) - max(bounds.minY, area.minY)
        return width > 0 && height > 0
    }
}

/// A click on a design screen inside an open map. The map stays open. A single click only selects
/// that screen. A double-click uses it, the same as ▶. Edit opens it for tweaking.
enum FlowMapEditing {
    @MainActor
    static func select(_ key: String, cardID: String, flow: PrototypeFlow, store: BoardStore) {
        guard flow.kind == .design,
              let node = flow.nodes.first(where: { $0.key == key }), node.screenID != nil else { return }
        store.edit { FlowCardShift.choose(key, cardID: cardID, in: &$0, ids: store.ids) }
        store.select([cardID])
    }

    /// Double-click: play from this screen, and leave the map open.
    @MainActor
    static func play(_ key: String, cardID: String, flow: PrototypeFlow, store: BoardStore, live: LiveScreenHost) {
        guard flow.kind == .design,
              let node = flow.nodes.first(where: { $0.key == key }),
              let boardID = PrototypeFlow.boardScreenID(for: node) else { return }
        store.edit { FlowCardShift.choose(key, cardID: cardID, in: &$0, ids: store.ids) }
        store.select([cardID])
        live.use(cardID, on: boardID)
    }

    /// Edit: open this screen for tweaking, and leave the map open.
    @MainActor
    static func edit(_ key: String, cardID: String, flow: PrototypeFlow, store: BoardStore, live: LiveScreenHost) {
        guard flow.kind == .design,
              let node = flow.nodes.first(where: { $0.key == key }),
              let boardID = PrototypeFlow.boardScreenID(for: node) else { return }
        store.edit { FlowCardShift.choose(key, cardID: cardID, in: &$0, ids: store.ids) }
        store.select([cardID])
        live.focus(cardID, on: boardID)
    }
}

/// Where a flow card's header row sits, in view points. It keeps its height at every zoom.
enum FlowCardPlacement {
    static let height = OrionSpacing.lg
    static let gap = ScreenPlayPlacement.gap
    /// An open map draws each screen's name just above it, so the header moves up one row more.
    static let mapNameRow = OrionSpacing.lg
    /// A header cut off by the board's edge stops this far inside it, clear of the board's border.
    static let edgeInset = OrionSpacing.lg

    /// The header row above the card, as wide as the part of the card that is on screen, or nil when
    /// the bar is hidden or off the board's view. Keeping it on screen keeps Fold in reach on a wide map.
    static func header(
        forCard box: CGRect, in viewSize: CGSize, expanded: Bool = false, zoom: Double = 1,
        hovered: Bool = false, selected: Bool = false, clearance: CGFloat = .infinity
    ) -> CGRect? {
        bar(forCard: box, in: viewSize, expanded: expanded, zoom: zoom, hovered: hovered, selected: selected, clearance: clearance)?.rect
    }

    static func bar(
        forCard box: CGRect, in viewSize: CGSize, expanded: Bool = false, zoom: Double = 1,
        hovered: Bool = false, selected: Bool = false, clearance: CGFloat = .infinity
    ) -> PlacedFrameBar? {
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }
        let onScreen = box.intersection(CGRect(origin: .zero, size: viewSize))
        let screenWidth = onScreen.isNull ? 0 : onScreen.width
        let layout = FrameBarLayout.decide(
            screenWidth: screenWidth, zoom: zoom, hovered: hovered, selected: selected, clearance: clearance)
        guard !layout.hidden else { return nil }
        let minX = max(box.minX, edgeInset)
        let maxX = min(box.maxX, viewSize.width - edgeInset)
        guard maxX - minX >= 1 else { return nil }
        let lift = gap + height + (expanded ? mapNameRow : 0)
        let rect = CGRect(x: minX, y: box.minY - lift, width: maxX - minX, height: height)
        guard rect.maxY > 0, rect.minY < viewSize.height else { return nil }
        return PlacedFrameBar(rect: rect, layout: layout)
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
    /// The card to outline after one of its screens was just saved.
    var highlightedCardID: String? = nil
    @Environment(\.colorScheme) private var scheme
    /// The site card in use for each Star, by element id. Design cards use `live` instead: Part 1
    /// never opens a live screen for a site card, and it doesn't remember a ▶ state for one.
    @State private var playingSite: [String: String] = [:]

    private struct Card {
        let element: BoardElement
        let state: FlowCardState
        let flow: PrototypeFlow
    }

    var body: some View {
        let boxes = FrameBars.viewBoxes(in: store)
        ZStack {
            ForEach(cards, id: \.element.id) { card in
                let box = store.camera.toView(BoardGeometry.box(of: card.element))
                let starID = flows.first(where: { $0.id == card.flow.id })?.starID
                let sitePlaying = starID.map { playingSite[$0.lowercased()] == card.element.id } ?? false
                if card.state.expanded, let map = FlowCards.map(for: card.element, flow: card.flow) {
                    FlowMapView(map: map, flow: card.flow, origin: box.origin, zoom: store.camera.zoom,
                                screenPicture: { boardID, fallback in
                                    let screen = screens.first { "ds-" + $0.id.lowercased() == boardID.lowercased() }
                                    return screenPicture(boardID, screen?.pixelSize ?? fallback)
                                }, selectedKey: card.state.shown ?? card.flow.start?.key,
                                onSelect: { key in
                                    if card.flow.kind == .design {
                                        FlowMapEditing.select(key, cardID: card.element.id, flow: card.flow, store: store)
                                    } else {
                                        selectNode(card, key: key)
                                    }
                                },
                                onOpen: { key in
                                    if card.flow.kind == .design {
                                        FlowMapEditing.play(key, cardID: card.element.id, flow: card.flow, store: store, live: live)
                                    } else {
                                        open(card, key: key)
                                        if let starID { playingSite[starID.lowercased()] = card.element.id }
                                    }
                                },
                                onChip: { showSides(card, of: $0) })
                } else if card.flow.kind == .site, let node = card.flow.node(key: card.state.shown) {
                    FlowCardSiteContent(
                        element: card.element, flow: card.flow, node: node, starID: starID ?? "",
                        isPlaying: sitePlaying, viewSize: box.size, zoom: store.camera.zoom, frame: frame)
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                }
                let free = FrameBarLayout.clearanceAbove(box, among: boxes)
                let clearance = free - (card.state.expanded ? FlowCardPlacement.mapNameRow : 0)
                if let bar = FlowCardPlacement.bar(
                    forCard: box, in: store.viewSize, expanded: card.state.expanded, zoom: store.camera.zoom,
                    hovered: store.hoveredElementID == card.element.id,
                    selected: store.selection.contains(card.element.id), clearance: clearance
                ) {
                    FlowCardHeader(
                        name: title(for: card), count: card.flow.screenCount, expanded: card.state.expanded,
                        canPlay: card.flow.kind == .design || (card.flow.kind == .site && starID != nil),
                        canEdit: card.flow.kind == .design,
                        playState: card.flow.kind == .site ? (sitePlaying ? .stop : .play) : live.playState(of: card.element.id),
                        canGoBack: live.canGoBack(card.element.id),
                        layout: bar.layout,
                        onPlay: {
                            if card.flow.kind == .site, let starID {
                                toggleSitePlay(elementID: card.element.id, starID: starID)
                            } else {
                                live.togglePlay(card.element.id)
                            }
                        },
                        onBack: { live.back(card.element.id) },
                        onEdit: { edit(card) },
                        onToggle: { toggle(card) })
                        .frame(width: bar.rect.width, height: bar.rect.height)
                        .position(x: bar.rect.midX, y: bar.rect.midY)
                }
                if highlightedCardID == card.element.id {
                    RoundedRectangle(cornerRadius: OrionRadius.medium)
                        .strokeBorder(OrionColorRole.selection.resolve(in: scheme), lineWidth: 3)
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                        .allowsHitTesting(false)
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

    /// The card's flow, or the path of flows play has walked, such as "Picnic Onboarding › Plan A Picnic".
    private func title(for card: Card) -> String {
        guard live.session?.elementID == card.element.id else { return card.flow.name }
        var ids: [String] = []
        if let route = live.route {
            ids = route.backStack + [route.current]
        } else if let current = live.session?.boardScreenID {
            ids = [current]
        }
        return FlowHandoff.headerTitle(
            cardName: card.flow.name, boardScreenIDs: ids, flows: flows, screens: screens)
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

    /// Edit on the card. An open map edits the selected screen. A folded card edits the screen it shows.
    private func edit(_ card: Card) {
        if live.session?.elementID == card.element.id, live.session?.inFlow == true {
            live.edit(card.element.id)
            return
        }
        if card.state.expanded {
            let key = card.state.shown ?? card.flow.start?.key
            if let key {
                FlowMapEditing.edit(key, cardID: card.element.id, flow: card.flow, store: store, live: live)
            }
            return
        }
        live.edit(card.element.id)
    }

    /// A single click on a site screen in the open map: select it, and leave the map open.
    private func selectNode(_ card: Card, key: String) {
        guard card.flow.nodes.contains(where: { $0.key == key }) else { return }
        store.edit { FlowCardShift.choose(key, cardID: card.element.id, in: &$0, ids: store.ids) }
        store.select([card.element.id])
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

/// A flow card's header row: name, and — when the card is hovered or selected and wide enough on
/// screen — the screen count, ‹, ▶/■, Edit, and See full flow / Fold. Otherwise just the name.
struct FlowCardHeader: View {
    let name: String
    let count: Int
    let expanded: Bool
    let canPlay: Bool
    let canEdit: Bool
    let playState: ScreenPlayState
    let canGoBack: Bool
    let layout: FrameBarLayout
    let onPlay: () -> Void
    let onBack: () -> Void
    let onEdit: () -> Void
    let onToggle: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: OrionSpacing.xs) {
            title
            if layout.showsControls, layout.density == .full {
                Text(FlowCardPlacement.countLabel(count))
                    .font(OrionFont.ui(size: OrionTextStyle.caption.size))
                    .foregroundStyle(OrionColorRole.textSecondary.resolve(in: scheme))
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if layout.showsControls {
                buttons(editLabel: layout.density == .full, iconToggle: layout.density != .full)
            }
        }
    }

    private var title: some View {
        Text(name)
            .font(OrionFont.ui(size: OrionTextStyle.caption.size, weight: .semibold))
            .foregroundStyle(OrionColorRole.textPrimary.resolve(in: scheme))
            .lineLimit(1)
            .truncationMode(.tail)
    }

    @ViewBuilder
    private func buttons(editLabel: Bool, iconToggle: Bool) -> some View {
        HStack(spacing: OrionSpacing.xxs) {
            if !expanded && canPlay && canGoBack { ScreenBackButton(action: onBack) }
            if !expanded && canPlay { ScreenPlayButton(state: playState, action: onPlay) }
            if canEdit { ScreenEditButton(showsLabel: editLabel, action: onEdit) }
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
