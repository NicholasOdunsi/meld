import Foundation

/// A screen, flow, or doc a long job is building or changing.
public struct WalyJobTarget: Equatable, Hashable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case screen, flow, doc
    }

    public var kind: Kind
    public var id: String

    public init(kind: Kind, id: String) {
        self.kind = kind
        self.id = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// One long build Waly is running. A new request can start beside it.
public struct WalyRunningJob: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var session: Int
    public var title: String
    public var tool: String
    public var targets: [WalyJobTarget]
    public var progress: String

    public init(id: UUID, session: Int, title: String, tool: String, targets: [WalyJobTarget], progress: String) {
        self.id = id
        self.session = session
        self.title = title
        self.tool = tool
        self.targets = targets
        self.progress = progress
    }
}

/// A request waiting for a slot, or for a job that is using the same screen, flow, or doc.
public struct WalyQueuedJob: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var session: Int
    public var title: String
    public var tool: String
    public var targets: [WalyJobTarget]

    public init(id: UUID, session: Int, title: String, tool: String, targets: [WalyJobTarget]) {
        self.id = id
        self.session = session
        self.title = title
        self.tool = tool
        self.targets = targets
    }
}

public enum WalyJobAdmission: Equatable, Sendable {
    case start
    case wait(title: String)
}

/// What the snapshot lists, so the model can see a job without the queue.
public struct WalySnapshotJob: Equatable, Sendable {
    public var title: String
    public var tool: String

    public init(title: String, tool: String) {
        self.title = title
        self.tool = tool
    }
}

/// Running long jobs and the requests waiting on them. At most three run at once.
public struct WalyJobs: Equatable, Sendable {
    public static let maxRunning = 3
    /// What the chip says while a request is still choosing its steps.
    public static let planningProgress = "Planning…"

    /// A short chip title taken from the request. Empty speech stays "Planning…".
    public static func planningTitle(for request: String) -> String {
        let trimmed = request.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !trimmed.isEmpty else { return planningProgress }
        let limit = 42
        guard trimmed.count > limit else { return trimmed }
        let end = trimmed.index(trimmed.startIndex, offsetBy: limit - 1)
        return String(trimmed[..<end]) + "…"
    }

    public private(set) var running: [WalyRunningJob] = []
    public private(set) var waiting: [WalyQueuedJob] = []

    public init() {}

    /// Overlap with a running job waits for that job. A full list waits for the oldest.
    public func admission(targets: [WalyJobTarget]) -> WalyJobAdmission {
        let wanted = Set(targets.filter { !$0.id.isEmpty })
        if !wanted.isEmpty, let overlap = running.first(where: { !Set($0.targets).isDisjoint(with: wanted) }) {
            return .wait(title: overlap.title)
        }
        if running.count >= Self.maxRunning, let oldest = running.first {
            return .wait(title: oldest.title)
        }
        return .start
    }

    public func blockingTitle(for targets: [WalyJobTarget]) -> String? {
        if case .wait(let title) = admission(targets: targets) { return title }
        return nil
    }

    /// The earliest queued request that can start now. A blocked request does not hold up the others.
    public func nextToStart() -> WalyQueuedJob? {
        waiting.first { job in
            if case .start = admission(targets: job.targets) { return true }
            return false
        }
    }

    @discardableResult
    public mutating func enqueue(session: Int, title: String, tool: String, targets: [WalyJobTarget]) -> WalyQueuedJob {
        let job = WalyQueuedJob(id: UUID(), session: session, title: title, tool: tool, targets: targets)
        waiting.append(job)
        return job
    }

    @discardableResult
    public mutating func takeNextToStart() -> WalyQueuedJob? {
        guard let next = nextToStart(), let index = waiting.firstIndex(where: { $0.id == next.id }) else { return nil }
        return waiting.remove(at: index)
    }

    public mutating func drop(id: UUID) {
        waiting.removeAll { $0.id == id }
    }

    /// Nil when three other jobs are already running. The same session refreshes its chip
    /// (planning becomes the build) instead of taking a second slot.
    @discardableResult
    public mutating func start(session: Int, title: String, tool: String, targets: [WalyJobTarget], progress: String) -> UUID? {
        if let index = running.firstIndex(where: { $0.session == session }) {
            running[index].title = title
            running[index].tool = tool
            running[index].targets = targets
            running[index].progress = progress
            return running[index].id
        }
        guard running.count < Self.maxRunning else { return nil }
        let id = UUID()
        running.append(WalyRunningJob(id: id, session: session, title: title, tool: tool, targets: targets, progress: progress))
        return id
    }

    /// Chips for every run except the one the figure is currently speaking for.
    public func beside(_ session: Int) -> [WalyRunningJob] {
        running.filter { $0.session != session }
    }

    public mutating func setProgress(session: Int, _ text: String) {
        guard let index = running.firstIndex(where: { $0.session == session }) else { return }
        running[index].progress = text
    }

    @discardableResult
    public mutating func finish(session: Int) -> WalyRunningJob? {
        guard let index = running.firstIndex(where: { $0.session == session }) else { return nil }
        return running.remove(at: index)
    }

    /// Esc cancels the focused session's job and its place in the queue. Other jobs keep running.
    @discardableResult
    public mutating func cancel(session: Int) -> WalyRunningJob? {
        waiting.removeAll { $0.session == session }
        return finish(session: session)
    }

    public mutating func cancelAll() {
        running.removeAll()
        waiting.removeAll()
    }

    public func snapshotJobs() -> [WalySnapshotJob] {
        running.map { WalySnapshotJob(title: $0.title, tool: $0.tool) }
    }

    public static func snapshotLine(_ jobs: [WalySnapshotJob]) -> String {
        guard !jobs.isEmpty else { return "" }
        return "Running: \(jobs.map { "\($0.title) (\($0.tool))" }.joined(separator: ", "))."
    }

    public func snapshotLine() -> String {
        Self.snapshotLine(snapshotJobs())
    }
}
