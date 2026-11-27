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
    /// Bumped by every summon and cancel; a start or stop from an older summon
    /// checks it and does nothing.
    @ObservationIgnored private var session = 0
    /// The microphone may be on: `start()` was called and no `stop()` has finished yet.
    @ObservationIgnored private var micOpen = false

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
    /// Also used when the workspace goes away, so it tears down the microphone
    /// and the wand cursor even when the state machine has nothing to cancel.
    func cancel() {
        let cancellable = state.next(.cancel) != nil
        guard cancellable || cursorShown || micOpen || reply != nil else { return }
        session += 1
        work?.cancel()
        work = nil
        if micOpen {
            listener.cancel()
            micOpen = false
        }
        showCursor(false)
        replyTimer?.cancel()
        reply = nil
        if cancellable { apply(.cancel) }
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
        session += 1
        let session = session
        apply(.tap)
        anchor = pointer
        if let pendingQuestion {
            say(pendingQuestion)
            self.pendingQuestion = nil
        } else {
            reply = nil
        }
        showCursor(true)
        micOpen = true
        work = Task { [weak self] in
            guard let self else { return }
            do throws(WalyListenerFailure) {
                try await self.listener.start()
                guard self.session == session, self.state == .summoned else { return }
                self.apply(.ready)
            } catch {
                guard self.session == session else { return }
                self.micOpen = false
                self.showCursor(false)
                self.say(WalyReply(text: error.message, style: .bubble))
                self.apply(.needsYou)
            }
        }
    }

    private func send() {
        let session = session
        let previous = work
        apply(.tap) // → thinking
        anchor = pointer
        showCursor(false)
        if reply?.style == .bubble { reply = nil }
        work = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            guard self.session == session else { return }
            let text = await self.listener.stop()
            guard self.session == session else { return }
            self.micOpen = false
            guard self.state == .thinking else { return }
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
