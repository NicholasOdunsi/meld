import Foundation
import Observation
import OrionAppCore

/// One workspace's Waly: summon → listen → send → reply, with timers for the
/// states that end on their own and for pills that fade.
@MainActor @Observable
final class WalyController {
    private(set) var state: WalyState = .resting
    private(set) var reply: WalyReply?
    var anchor: CGPoint = .zero
    var pointer: CGPoint = .zero
    var pendingQuestion: WalyReply?
    @ObservationIgnored var onSend: (@MainActor (String) async -> Void)?

    let listener: any WalyListening
    @ObservationIgnored private let cursor: @MainActor (Bool) -> Void
    @ObservationIgnored private var cursorShown = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var stateTimer: Task<Void, Never>?
    @ObservationIgnored private var replyTimer: Task<Void, Never>?

    static let pillLifetime: Duration = .seconds(4)

    init(listener: any WalyListening = WalyListener(),
         cursor: @escaping @MainActor (Bool) -> Void = { $0 ? WalyCursor.push() : WalyCursor.pop() }) {
        self.listener = listener
        self.cursor = cursor
    }

    /// ⌥ was tapped.
    func tap() {
        if state.isListening { send() } else if state.next(.tap) != nil { summon() }
    }

    /// esc: stop listening, or dismiss what Waly is showing.
    func cancel() {
        guard state.next(.cancel) != nil else { return }
        work?.cancel()
        if state.isListening { listener.cancel() }
        showCursor(false)
        reply = nil
        apply(.cancel)
    }

    func apply(_ event: WalyState.Event) {
        guard let next = state.next(event) else { return }
        state = next
        stateTimer?.cancel()
        if next == .resting, reply?.style == .bubble { reply = nil }
        if let timeout = next.timeout {
            stateTimer = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled, let self, self.state == next else { return }
                self.apply(.timeout)
            }
        }
    }

    func say(_ reply: WalyReply) {
        self.reply = reply
        replyTimer?.cancel()
        guard reply.style == .pill else { return }
        replyTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.pillLifetime)
            guard !Task.isCancelled, let self, self.reply == reply else { return }
            self.reply = nil
        }
    }

    /// Tests: wait for the current start or stop to finish.
    func settle() async { await work?.value }

    private func summon() {
        apply(.tap)
        anchor = pointer
        if let pendingQuestion {
            say(pendingQuestion)
            self.pendingQuestion = nil
        } else {
            reply = nil
        }
        showCursor(true)
        work = Task { [weak self] in
            guard let self else { return }
            do throws(WalyListenerFailure) {
                try await self.listener.start()
                guard !Task.isCancelled, self.state == .summoned else { return }
                self.apply(.ready)
            } catch {
                guard !Task.isCancelled else { return }
                self.showCursor(false)
                self.say(WalyReply(text: error.message, style: .bubble))
                self.apply(.needsYou)
            }
        }
    }

    private func send() {
        let previous = work
        apply(.tap) // → thinking
        anchor = pointer
        showCursor(false)
        if reply?.style == .bubble { reply = nil }
        work = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            let text = await self.listener.stop()
            guard !Task.isCancelled, self.state == .thinking else { return }
            guard !text.isEmpty else {
                self.say(.pill("Didn't catch that. Tap ⌥ and try again"))
                self.apply(.nothingHeard)
                return
            }
            await self.onSend?(text)
        }
    }

    private func showCursor(_ shown: Bool) {
        guard shown != cursorShown else { return }
        cursorShown = shown
        cursor(shown)
    }
}
