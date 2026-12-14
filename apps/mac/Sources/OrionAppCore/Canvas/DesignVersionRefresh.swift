import Foundation

/// What Canvas does when a design screen's current version changes: the stream copy, the live pages
/// still showing the old one, and the flow card that should bring the edited screen forward.
///
/// Pictures and the screen-card cache are keyed by version, so a stream that still names the old
/// version keeps drawing it. A page the engine already opened keeps that copy until it is opened again.
public enum DesignVersionRefresh {
    /// A live page, the one on screen or a neighbour opened ahead of it.
    public struct Page: Equatable, Sendable {
        public var boardScreenID: String
        /// The version the engine loaded. Nil while the page has not finished opening.
        public var loadedVersionID: String?

        public init(boardScreenID: String, loadedVersionID: String?) {
            self.boardScreenID = boardScreenID
            self.loadedVersionID = loadedVersionID
        }
    }

    /// Fold the card onto this screen, or leave it when it already shows that screen.
    public struct Reveal: Equatable, Sendable {
        public var cardID: String
        public var key: String
        /// True when the folded card is showing a different screen.
        public var changeShown: Bool

        public init(cardID: String, key: String, changeShown: Bool) {
            self.cardID = cardID
            self.key = key
            self.changeShown = changeShown
        }
    }

    public struct Decision: Equatable, Sendable {
        /// The stream's copy of this screen is not the promoted version yet.
        public var replaceVersion: Bool
        /// Board screen ids whose open page loaded a different version. A page still opening is left out.
        public var reopen: [String]
        /// Set when the screen lives in a folded flow card.
        public var reveal: Reveal?
        /// The card to flash. An open map keeps its shape and still flashes.
        public var highlightCardID: String?

        public init(replaceVersion: Bool, reopen: [String], reveal: Reveal?, highlightCardID: String?) {
            self.replaceVersion = replaceVersion
            self.reopen = reopen
            self.reveal = reveal
            self.highlightCardID = highlightCardID
        }
    }

    /// Holds a promoted version over a stream snapshot that still has the previous one.
    /// A snapshot that already has this version, or a different one, drops the pin.
    public struct VersionPin: Equatable, Sendable {
        public var screenID: String
        public var previous: String?
        public var promoted: String

        public init(screenID: String, previous: String?, promoted: String) {
            self.screenID = screenID
            self.previous = previous
            self.promoted = promoted
        }
    }

    public static func boardScreenID(for screenID: String) -> String {
        "ds-" + screenID.lowercased()
    }

    public static func decide(
        screenID: String, versionID: String, screens: [StreamScreen], flows: [StreamFlow],
        elements: [BoardElement], pages: [Page]
    ) -> Decision {
        let id = screenID.lowercased()
        let board = boardScreenID(for: screenID)
        let current = screens.first { $0.id.lowercased() == id }
        let replace = current?.versionID?.lowercased() != versionID.lowercased()
        var reopen: [String] = []
        var seen = Set<String>()
        for page in pages {
            guard page.boardScreenID.lowercased() == board,
                  let loaded = page.loadedVersionID,
                  loaded.lowercased() != versionID.lowercased(),
                  seen.insert(page.boardScreenID.lowercased()).inserted else { continue }
            reopen.append(page.boardScreenID)
        }
        let placed = placement(of: current, flows: flows, screens: screens, elements: elements)
        return Decision(replaceVersion: replace, reopen: reopen, reveal: placed?.reveal, highlightCardID: placed?.cardID)
    }

    /// Applies pins to a freshly posted snapshot. A pin survives only while the snapshot still
    /// names the version the screen had when the promotion was noticed.
    public static func apply(_ pins: [VersionPin], to snapshot: StreamSnapshot) -> (snapshot: StreamSnapshot, pins: [VersionPin]) {
        guard !pins.isEmpty else { return (snapshot, []) }
        var next = snapshot
        var kept: [VersionPin] = []
        for pin in pins {
            guard let screen = next.screens.first(where: { $0.id.lowercased() == pin.screenID.lowercased() }) else {
                kept.append(pin)
                continue
            }
            if screen.versionID?.lowercased() == pin.promoted.lowercased() { continue }
            let incoming = screen.versionID?.lowercased()
            let previous = pin.previous?.lowercased()
            let stillOld = incoming == previous
            guard stillOld else { continue }
            next = next.replacingVersion(of: pin.screenID, with: pin.promoted)
            kept.append(pin)
        }
        return (next, kept)
    }

    private static func placement(
        of screen: StreamScreen?, flows: [StreamFlow], screens: [StreamScreen], elements: [BoardElement]
    ) -> (cardID: String, reveal: Reveal?)? {
        guard let screen, let key = screen.screenKey,
              let flow = FlowHandoff.owningFlow(of: key, flows: flows, screens: screens),
              let element = elements.first(where: { item in
                  guard !item.isDeleted, let state = FlowCardState(element: item) else { return false }
                  return state.flowID.lowercased() == flow.id.lowercased()
              }),
              let state = FlowCardState(element: element) else { return nil }
        guard !state.expanded else { return (element.id, nil) }
        let start = flow.plan.screens.first { $0.role == .main }?.key
        let showing = state.shown ?? start
        return (element.id, Reveal(cardID: element.id, key: key, changeShown: showing != key))
    }
}
