/// When the board should be saved. Times are seconds on any steady clock.
public struct BoardSyncPlan: Equatable, Sendable {
    public static let debounce = 0.8
    public static let retryDelays: [Double] = [2, 5, 15]

    public enum Phase: Equatable, Sendable {
        case clean
        case dirty(since: Double)
        case saving
        case retrying(at: Double, attempt: Int)
        case failed
        case conflict
    }

    public private(set) var phase: Phase = .clean
    public private(set) var revision: Int
    private var editedWhileSaving = false
    private var attempt = 0

    public init(revision: Int) { self.revision = revision }

    public var isBlocked: Bool { phase == .conflict }
    public var hasUnsavedChanges: Bool { phase != .clean }

    public mutating func edited(at now: Double) {
        switch phase {
        case .clean, .dirty: phase = .dirty(since: now)
        case .saving: editedWhileSaving = true
        case .retrying, .failed, .conflict: break // a retry sends the whole board, this edit included
        }
    }

    public func nextSaveTime() -> Double? {
        switch phase {
        case .dirty(let since): since + Self.debounce
        case .retrying(let at, _): at
        default: nil
        }
    }

    /// Starts a save if one is due (or `force`), returning the revision the save must expect.
    public mutating func beginSave(at now: Double, force: Bool = false) -> Int? {
        guard let due = nextSaveTime(), force || now >= due else { return nil }
        phase = .saving
        editedWhileSaving = false
        return revision
    }

    public mutating func finish(_ result: BoardSaveResult, at now: Double) {
        guard phase == .saving else { return }
        switch result {
        case .saved(let next):
            revision = next
            attempt = 0
            phase = editedWhileSaving ? .dirty(since: now) : .clean
        case .conflict:
            phase = .conflict
        case .failed:
            attempt += 1
            phase = attempt <= Self.retryDelays.count ? .retrying(at: now + Self.retryDelays[attempt - 1], attempt: attempt) : .failed
        }
        editedWhileSaving = false
    }

    /// "Retry save" after the automatic retries ran out.
    public mutating func retry(at now: Double) {
        guard phase == .failed else { return }
        attempt = 0
        phase = .dirty(since: now - Self.debounce)
    }

    public mutating func reset(revision: Int) {
        self.revision = revision
        phase = .clean
        attempt = 0
        editedWhileSaving = false
    }
}
