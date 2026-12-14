import CoreGraphics

/// How a sleeping screen's picture stands right now.
public enum SleepingPicturePhase: Equatable, Sendable {
    /// The picture is for this exact version and size.
    case ready
    /// An older picture is showing while a new one is made.
    case refreshing
    /// There is no picture yet; one is being made.
    case rendering
    /// There is no picture and the last tries failed.
    case unavailable
}

/// What a sleeping frame draws at its current size on screen. It is never nothing.
public enum SleepingFrameLook: Equatable, Sendable {
    /// The picture, drawn scaled to the frame, at any zoom.
    case picture
    /// A quiet filled box. The caption is only there when the box is big enough to read it.
    case placeholder(caption: String?)
}

public enum SleepingFramePlan {
    /// Narrower than this on screen, a caption would be a smudge.
    public static let captionMinWidth: CGFloat = 140

    public static func look(phase: SleepingPicturePhase, onScreenWidth: CGFloat) -> SleepingFrameLook {
        switch phase {
        case .ready, .refreshing:
            return .picture
        case .rendering:
            return .placeholder(caption: onScreenWidth >= captionMinWidth ? "Making a picture…" : nil)
        case .unavailable:
            return .placeholder(caption: onScreenWidth >= captionMinWidth ? "Double-click to use it" : nil)
        }
    }
}

/// The pictures of sleeping screens, one per frame, and what each one was made from.
///
/// A picture belongs to a version (`revision`) and a size. When either changes, the old picture
/// keeps showing and one new render is asked for, once. `adopt` stores a picture taken from the
/// live screen, which is newer than anything still being rendered. The book is a plain value: the
/// caller does the rendering and reports back with `finish`.
public struct SleepingPictureBook<Picture> {
    /// Failed renders for one version before the book stops asking.
    public static var maxFailures: Int { 3 }
    /// A frame within this many points of the rendered size shares its picture.
    public static var sizeTolerance: CGFloat { 2 }

    public struct Lookup {
        public var picture: Picture?
        public var phase: SleepingPicturePhase
        /// Set when the caller should start a render. Hand it back to `finish`.
        public var ticket: Int?
    }

    private struct Entry {
        var picture: Picture
        var revision: String
        var size: CGSize
        /// Made before the screen's version was known: it takes the first version that shows up.
        var provisional: Bool
        var ticket: Int
    }

    private struct Flight {
        var ticket: Int
        var revision: String
        var size: CGSize
    }

    private var entries: [String: Entry] = [:]
    private var flights: [String: Flight] = [:]
    private var failures: [String: (revision: String, count: Int)] = [:]
    private var lastTicket = 0

    public init() {}

    /// `canRender` is false while nothing can be rendered yet (the screen is still being built).
    public mutating func lookup(frame: String, revision: String, size: CGSize, canRender: Bool = true) -> Lookup {
        if var entry = entries[frame], entry.provisional, entry.revision != revision {
            entry.revision = revision
            entry.provisional = false
            entries[frame] = entry
        }
        let entry = entries[frame]
        if let entry, entry.revision == revision, Self.sameSize(entry.size, size) {
            return Lookup(picture: entry.picture, phase: .ready, ticket: nil)
        }
        let gaveUp = (failures[frame].map { $0.revision == revision && $0.count >= Self.maxFailures }) ?? false
        let picture = entry?.picture
        if gaveUp { return Lookup(picture: picture, phase: picture == nil ? .unavailable : .refreshing, ticket: nil) }
        let phase: SleepingPicturePhase = picture == nil ? .rendering : .refreshing
        guard canRender else { return Lookup(picture: picture, phase: phase, ticket: nil) }
        if let flight = flights[frame], flight.revision == revision, Self.sameSize(flight.size, size) {
            return Lookup(picture: picture, phase: phase, ticket: nil)
        }
        lastTicket += 1
        flights[frame] = Flight(ticket: lastTicket, revision: revision, size: size)
        return Lookup(picture: picture, phase: phase, ticket: lastTicket)
    }

    /// A render finished. `picture` is nil when it failed. Returns true when something visible changed.
    @discardableResult
    public mutating func finish(frame: String, ticket: Int, revision: String, size: CGSize, picture: Picture?) -> Bool {
        if flights[frame]?.ticket == ticket { flights[frame] = nil }
        guard let picture else {
            let count = (failures[frame].flatMap { $0.revision == revision ? $0.count : nil } ?? 0) + 1
            failures[frame] = (revision, count)
            return count >= Self.maxFailures && entries[frame] == nil
        }
        // A picture taken from the live screen after this render started is newer.
        guard ticket > (entries[frame]?.ticket ?? 0) else { return false }
        entries[frame] = Entry(picture: picture, revision: revision, size: size, provisional: false, ticket: ticket)
        failures[frame] = nil
        return true
    }

    /// A picture taken from the screen itself (when it was awake, or read back from disk).
    /// A nil `revision` means the version isn't known yet.
    public mutating func adopt(frame: String, revision: String?, size: CGSize, picture: Picture) {
        lastTicket += 1
        entries[frame] = Entry(
            picture: picture, revision: revision ?? "", size: size, provisional: revision == nil, ticket: lastTicket)
        failures[frame] = nil
    }

    /// Forgets a frame's picture, as when its screen is gone.
    public mutating func remove(frame: String) {
        entries[frame] = nil
        flights[frame] = nil
        failures[frame] = nil
    }

    private static func sameSize(_ a: CGSize, _ b: CGSize) -> Bool {
        abs(a.width - b.width) <= sizeTolerance && abs(a.height - b.height) <= sizeTolerance
    }
}

/// What a screen's frame shows while it wakes up. The sleeping picture stays until the live page
/// has painted, so there is never a blank flash between the two.
public enum LiveWakeStage: Equatable, Sendable {
    /// The engine is still getting the screen ready. Picture, with an "Opening" hint.
    case opening
    /// The page is loaded but hasn't painted. Picture still, page kept out of sight.
    case loading
    /// The page has painted. It's what shows now.
    case live
    /// It couldn't open. Picture, with the error.
    case failed

    public var showsLivePage: Bool { self == .live }
    public var showsOpeningHint: Bool { self == .opening || self == .loading }

    /// `painted` stays true across reloads of the same page (a tweak), so an edit doesn't cover it again.
    /// `stuck` pages stay up so their "stopped responding" card can sit over them.
    public static func stage(opening: Bool, failed: Bool, stuck: Bool, hasDocument: Bool, painted: Bool) -> LiveWakeStage {
        if failed { return painted ? .live : .failed }
        if painted { return .live }
        if stuck { return .live }
        if opening || !hasDocument { return .opening }
        return .loading
    }
}
