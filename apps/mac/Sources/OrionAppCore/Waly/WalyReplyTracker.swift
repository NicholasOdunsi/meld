/// Watches stream snapshots after Waly sends, and turns them into Waly events:
/// the request appearing (working), the agent's reply (bubble or pill), and the
/// request's Star status (working, needs you, stuck, done).
public struct WalyReplyTracker: Sendable {
    public enum Event: Equatable, Sendable {
        case state(WalyState.Event)
        case say(WalyReply)
    }

    private let known: Set<String>
    private var requestID: String?
    private var spoken: Set<String> = []
    private var shown: Set<String> = []
    private var lastStatus: StreamStar.Status?
    private var finished = false
    private var reportedWorking = false
    /// A pill was spoken before any Star existed while the agent was still busy.
    private var awaitingEnd = false

    public init(knownMessageIDs: Set<String>) { known = knownMessageIDs }

    /// True once this request has shown one of Orion's answers.
    public var answered: Bool { !shown.isEmpty }
    /// The messages that are this request's: its own, and the answers it has shown.
    public var claimed: Set<String> { shown.union(requestID.map { [$0] } ?? []) }

    /// `taken` holds what other open requests claimed, so one answer is not shown twice.
    public mutating func update(messages: [StreamMessage], stars: [StreamStar], busy: Bool = false,
                                taken: Set<String> = []) -> [Event] {
        guard !finished else { return [] }
        var events: [Event] = []
        if requestID == nil {
            guard let request = messages.first(where: { !$0.isOrion && !known.contains($0.id) }) else { return [] }
            requestID = request.id
            reportedWorking = true
            events.append(.state(.working))
        }
        guard let requestID, let requestIndex = messages.firstIndex(where: { $0.id == requestID }) else { return events }
        let star = stars.first { $0.sourceMessageID == requestID || $0.followupMessageIDs.contains(requestID) }
        let status = star?.status
        let statusChanged = status != lastStatus
        lastStatus = status

        // A reply that names another request's message is that request's answer.
        let unheard = messages[messages.index(after: requestIndex)...].filter {
            $0.isOrion && !known.contains($0.id) && !spoken.contains($0.id)
                && ($0.replyToID == requestID || !($0.replyToID.map(taken.contains) ?? false))
        }
        let replies = unheard.filter { !taken.contains($0.id) }
        if let reply = replies.last {
            spoken.formUnion(replies.map(\.id))
            shown.insert(reply.id)
            let said = WalyReply.classify(reply.text, status: status)
            events.append(.say(said))
            if said.style == .bubble {
                reportedWorking = false
                awaitingEnd = false
                events.append(.state(.needsYou))
                return events
            }
            if status == nil, busy {
                awaitingEnd = true // Acknowledgement before the Star exists: keep tracking.
            } else if status != .working, status != .stuck {
                finished = true
                events.append(.state(.done))
                return events
            }
        } else if status == nil, !unheard.isEmpty {
            awaitingEnd = true // Another request showed it. Without a Star, this ends when Orion does.
        }
        if awaitingEnd, status == nil, !busy {
            finished = true
            events.append(.state(.done))
            return events
        }
        guard statusChanged, let status else { return events }
        switch status {
        case .working:
            if !reportedWorking {
                reportedWorking = true
                events.append(.state(.working))
            }
        case .stuck:
            finished = true
            events += [.say(.pill("I got stuck. Tap ⌥ to tell me more")), .state(.stuck)]
        case .done:
            finished = true
            if spoken.isEmpty, unheard.isEmpty { events.append(.say(.pill("Done"))) }
            events.append(.state(.done))
        case .needs_you:
            break // Waits for the agent's question to arrive as a message.
        }
        return events
    }
}
