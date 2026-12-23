import AVFAudio
import AppKit
import AVFoundation
import Foundation
import Observation
import Speech
import Synchronization

enum WalyListenerFailure: Error, Equatable {
    case microphoneDenied, speechDenied, unsupportedLanguage, audio(String)

    var message: String {
        switch self {
        case .microphoneDenied: "I can't hear you yet. Turn on the microphone for Orion in System Settings → Privacy & Security → Microphone."
        case .speechDenied: "I can't understand speech yet. Turn on Speech Recognition for Orion in System Settings → Privacy & Security."
        case .unsupportedLanguage: "I can't understand this Mac's language yet."
        case .audio: "I couldn't open the microphone. Tap ⌥ to try again"
        }
    }
}

@MainActor
protocol WalyListening: AnyObject {
    var transcript: String { get }
    var isPreparing: Bool { get }
    func start() async throws(WalyListenerFailure)
    func stop() async -> String
    func cancel()
    /// `handler` runs when the microphone went away mid-recording and could not be reopened.
    /// What was heard so far is kept, so stop() still returns it.
    func whenMicrophoneLost(_ handler: @escaping @MainActor () -> Void)
}

extension WalyListening {
    func whenMicrophoneLost(_ handler: @escaping @MainActor () -> Void) {}
}

/// A piece of text the speech engine heard. Volatile pieces are replaced by the next piece.
struct WalyHeard: Sendable, Equatable {
    var text: String
    var isFinal: Bool
}

/// One recording's speech engine: audio goes in through the stream it was started with,
/// text comes out of `results`.
struct WalySpeechSession: @unchecked Sendable {
    let format: AVAudioFormat
    let results: AsyncThrowingStream<WalyHeard, any Error>
    /// Finishes the input and waits for the last result. May wait forever with no sound.
    let finish: @Sendable () async -> Void
    /// Stops at once; `finish` and `results` return soon after.
    let cancel: @Sendable () async -> Void
}

/// What the listener needs from the system, so the whole start/stop/restart flow can be tested
/// without a microphone or the speech engine.
@MainActor
protocol WalyListenerParts {
    /// The two permissions, each of which may put up its own prompt.
    func authorizeMicrophone() async throws(WalyListenerFailure)
    func authorizeSpeech() async throws(WalyListenerFailure)
    /// Starts speech recognition reading `audio`. `preparing` is true while a model downloads.
    func startSpeech(reading audio: AsyncStream<AnalyzerInput>,
                     preparing: @escaping @MainActor (Bool) -> Void) async throws(WalyListenerFailure) -> WalySpeechSession
    /// Opens the microphone, converting into `format` and yielding to `continuation`.
    /// `changed` runs when the input changed under it (device added or removed, Mac woke up),
    /// after which the microphone may hear nothing until it is reopened.
    func openMicrophone(to format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation,
                        changed: @escaping @MainActor () -> Void) throws(WalyListenerFailure) -> WalyMicrophone
}

/// Waly's ears: the microphone fed into Apple's on-device SpeechAnalyzer.
/// Volatile results give live text; stop() finalises and returns the whole transcript.
@MainActor @Observable
final class WalyListener: WalyListening {
    private(set) var transcript = ""
    private(set) var isPreparing = false

    /// How many times one recording may reopen the microphone before Waly says it lost it.
    static let reopenLimit = 8
    /// The waits before trying again when the new input won't open. A device that is still
    /// connecting, or a Mac that just woke, often needs a moment.
    static let retryDelays: [Duration] = [.milliseconds(100), .milliseconds(250), .milliseconds(500), .milliseconds(750)]

    @ObservationIgnored private let parts: any WalyListenerParts
    @ObservationIgnored private var microphone: WalyMicrophone?
    @ObservationIgnored private var speech: WalySpeechSession?
    @ObservationIgnored private var input: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var results: Task<Void, Never>?
    @ObservationIgnored private var finalized = ""
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var reopens = 0
    @ObservationIgnored private var lost: (@MainActor () -> Void)?
    /// The stop in progress, so a second stop waits for it instead of tearing down twice.
    @ObservationIgnored private var stopping: Task<String, Never>?

    init(parts: any WalyListenerParts = SystemWalyParts()) {
        self.parts = parts
    }

    func whenMicrophoneLost(_ handler: @escaping @MainActor () -> Void) { lost = handler }

    func start() async throws(WalyListenerFailure) {
        cancel()
        generation += 1
        let session = generation
        transcript = ""
        finalized = ""
        reopens = 0
        try await parts.authorizeMicrophone()
        guard session == generation else { return } // Cancelled at that prompt: don't show the next.
        try await parts.authorizeSpeech()
        guard session == generation else { return }
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let speech: WalySpeechSession
        do {
            speech = try await parts.startSpeech(reading: stream) { [weak self] preparing in
                guard let self, self.generation == session else { return }
                self.isPreparing = preparing
            }
        } catch {
            continuation.finish()
            guard session == generation else { return }
            cancel()
            throw error
        }
        guard session == generation else {
            continuation.finish()
            await speech.cancel()
            return
        }
        self.speech = speech
        input = continuation
        results = Task { [weak self] in
            do {
                for try await heard in speech.results {
                    guard let self else { return }
                    if heard.isFinal {
                        self.finalized += heard.text
                        self.transcript = self.finalized
                    } else {
                        self.transcript = self.finalized + heard.text
                    }
                }
            } catch {
                // Cancelled or finished; the transcript so far stands.
            }
        }
        do {
            microphone = try openMicrophone(session)
        } catch {
            cancel()
            throw error
        }
    }

    private func openMicrophone(_ session: Int) throws(WalyListenerFailure) -> WalyMicrophone {
        guard let speech, let input else { throw .audio("Not listening") }
        return try parts.openMicrophone(to: speech.format, continuation: input) { [weak self] in
            self?.microphoneChanged(session)
        }
    }

    /// The input changed under a live recording (AirPods connected, a device was unplugged, the Mac
    /// woke up). AVAudioEngine stops itself then, so the old microphone would hear nothing. Open a
    /// fresh one into the same speech session: the words already heard stay, and new ones join them.
    private func microphoneChanged(_ session: Int) {
        guard session == generation, input != nil, microphone != nil else { return }
        stopAudio()
        reopens += 1
        // The speech session stays open when the microphone is lost, so tapping ⌥ still sends what was heard.
        guard reopens <= Self.reopenLimit else {
            lost?()
            return
        }
        guard !reopen(session) else { return }
        Task { [weak self] in
            for delay in Self.retryDelays {
                try? await Task.sleep(for: delay)
                // A stop, cancel or new recording during the wait ends the retrying.
                guard let self, session == self.generation else { return }
                if self.reopen(session) { return }
            }
            self?.lost?()
        }
    }

    private func reopen(_ session: Int) -> Bool {
        microphone = try? openMicrophone(session)
        return microphone != nil
    }

    /// Safe to call at any time and any number of times: with nothing open it just returns the
    /// transcript, and a stop while another is finishing waits for that one.
    func stop() async -> String {
        if let stopping { return await stopping.value }
        generation += 1 // A start still opening the microphone gives up instead of opening it after this.
        stopAudio()
        input?.finish()
        input = nil
        let finishing = speech, reading = results
        guard finishing != nil || reading != nil else { return trimmedTranscript }
        // The speech engine can wait forever for a last result when the microphone stopped before
        // any sound arrived (two quick taps). Give it a few seconds, then stop it and keep what was heard.
        let task = Task { [weak self] () -> String in
            await Self.finish(within: .seconds(3)) {
                if let finishing { await finishing.finish() }
                await reading?.value
            } giveUp: {
                reading?.cancel()
                if let finishing { Task { await finishing.cancel() } }
            }
            return self?.trimmedTranscript ?? ""
        }
        stopping = task
        let text = await task.value
        // A cancel or a new start during the wait owns these now; only clear what this stop finished.
        if stopping == task {
            stopping = nil
            speech = nil
        }
        if let reading, results == reading { results = nil }
        return text
    }

    private var trimmedTranscript: String { transcript.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Runs `work`; if it hasn't returned within `limit`, calls `giveUp`, which must make `work` return.
    static func finish(within limit: Duration, _ work: () async -> Void,
                       giveUp: @escaping @MainActor () -> Void) async {
        let timer = Task { @MainActor in
            try? await Task.sleep(for: limit)
            if !Task.isCancelled { giveUp() }
        }
        await work()
        timer.cancel()
    }

    func cancel() {
        generation += 1
        stopAudio()
        input?.finish()
        input = nil
        results?.cancel()
        results = nil
        if let speech { Task { await speech.cancel() } }
        speech = nil
        isPreparing = false
        stopping = nil // Its speech session was cancelled above, so it returns on its own.
    }

    private func stopAudio() {
        microphone?.shutDown()
        microphone = nil
    }
}

/// The real microphone and speech engine.
struct SystemWalyParts: WalyListenerParts {
    func authorizeMicrophone() async throws(WalyListenerFailure) {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw .microphoneDenied }
    }

    func authorizeSpeech() async throws(WalyListenerFailure) {
        guard await Self.speechAuthorized() else { throw .speechDenied }
    }

    func startSpeech(reading audio: AsyncStream<AnalyzerInput>,
                     preparing: @escaping @MainActor (Bool) -> Void) async throws(WalyListenerFailure) -> WalySpeechSession {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { throw .unsupportedLanguage }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults], attributeOptions: [])
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                preparing(true)
                defer { preparing(false) }
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw WalyListenerFailure.audio("No audio format")
            }
            try await analyzer.start(inputSequence: audio)
            let (results, continuation) = AsyncThrowingStream.makeStream(of: WalyHeard.self)
            let reader = Task {
                do {
                    for try await result in transcriber.results {
                        continuation.yield(WalyHeard(text: String(result.text.characters), isFinal: result.isFinal))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in reader.cancel() }
            return WalySpeechSession(format: format, results: results,
                                     finish: { try? await analyzer.finalizeAndFinishThroughEndOfInput() },
                                     cancel: { await analyzer.cancelAndFinishNow() })
        } catch let failure as WalyListenerFailure {
            throw failure
        } catch {
            throw .audio(error.localizedDescription)
        }
    }

    func openMicrophone(to format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation,
                        changed: @escaping @MainActor () -> Void) throws(WalyListenerFailure) -> WalyMicrophone {
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let micFormat = node.outputFormat(forBus: 0)
        guard micFormat.sampleRate > 0, micFormat.channelCount > 0 else { throw .audio("No microphone") }
        guard WalyAudioFeed.canConvert(from: micFormat, to: format) else {
            throw .audio("Unsupported microphone format")
        }
        // The device can change after the check above. Buffers that then turn out unconvertible
        // are handled as another change, so the reopen reports the format or gives up.
        let feed = WalyAudioFeed(to: format, continuation: continuation, unsupported: changed)
        Self.installTap(on: node, feed: feed)
        let microphone = WalyMicrophone(engine: engine, feed: feed)
        microphone.watchForChanges(of: engine, then: changed)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            microphone.shutDown()
            throw .audio(error.localizedDescription)
        }
        return microphone
    }

    /// Nonisolated so the tap closure is not inferred @MainActor (it runs on the audio thread).
    /// The closure holds only the feed, never the listener, so nothing it touches is main-actor state.
    private nonisolated static func installTap(on node: AVAudioInputNode, feed: WalyAudioFeed) {
        // No format: passing one read earlier raises an Objective-C exception, which Swift can't
        // catch, if the device changed since. The feed converts from whatever the buffers carry.
        node.installTap(onBus: 0, bufferSize: 4096, format: nil) { @Sendable buffer, _ in
            feed.push(buffer)
        }
    }

    private nonisolated static func speechAuthorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status == .authorized) }
            }
        default: return false
        }
    }
}

/// The parts of the audio engine the microphone tears down, so the order can be tested without a microphone.
protocol WalyAudioEngine: AnyObject {
    func stop()
    func removeInputTap()
}

extension AVAudioEngine: WalyAudioEngine {
    func removeInputTap() { inputNode.removeTap(onBus: 0) }
}

/// One open microphone: the engine, the feed its tap pushes into, and what it is watching.
@MainActor
final class WalyMicrophone {
    private var engine: (any WalyAudioEngine)?
    private let feed: WalyAudioFeed
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []

    init(engine: any WalyAudioEngine, feed: WalyAudioFeed) {
        self.engine = engine
        self.feed = feed
    }

    var isOpen: Bool { engine != nil }

    /// Reports the two things after which AVAudioEngine stops itself and does not start again:
    /// its input changing, and the Mac waking up.
    func watchForChanges(of engine: AnyObject, in center: NotificationCenter = .default,
                         wakeIn workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
                         then: @escaping @MainActor () -> Void) {
        watch(center, .AVAudioEngineConfigurationChange, object: engine, then: then)
        watch(workspace, NSWorkspace.didWakeNotification, object: nil, then: then)
    }

    /// Runs `then` on the main actor when `name` is posted, until shutDown().
    private func watch(_ center: NotificationCenter, _ name: Notification.Name, object: AnyObject?,
                       then: @escaping @MainActor () -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { _ in
            MainActor.assumeIsolated { then() }
        }
        observers.append((center, token))
    }

    /// Closes the microphone; later calls do nothing.
    ///
    /// The order matters. Removing the tap while the engine is still running makes AVAudioEngine
    /// rewire its graph under the live audio thread, and stopping it straight after can leave that
    /// thread calling an input callback that is already gone (Orion 1.0.56 crashed at address 0 on
    /// com.apple.audio.IOThread.client this way). So: drop late buffers, stop the engine, which
    /// waits for the audio cycle in flight to end, and only then remove the tap.
    func shutDown() {
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        guard let engine else { return }
        self.engine = nil
        feed.close()
        engine.stop()
        engine.removeInputTap()
    }
}

/// Runs on the audio thread: converts microphone buffers to the analyzer's format.
/// Once closed it drops buffers, so a tap callback that races the stop hands nothing on.
final class WalyAudioFeed: @unchecked Sendable {
    /// The format of the last buffer and its converter. Only push() touches these, and one tap's
    /// callbacks never overlap.
    private var source: AVAudioFormat?
    private var converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let unsupported: @MainActor () -> Void
    private let closed = Atomic<Bool>(false)

    /// `unsupported` runs if buffers arrive in a format that can't be converted.
    init(to format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation,
         unsupported: @escaping @MainActor () -> Void = {}) {
        self.format = format
        self.continuation = continuation
        self.unsupported = unsupported
    }

    static func canConvert(from source: AVAudioFormat, to format: AVAudioFormat) -> Bool {
        source == format || AVAudioConverter(from: source, to: format) != nil
    }

    var isClosed: Bool { closed.load(ordering: .acquiring) }

    func close() { closed.store(true, ordering: .releasing) }

    func push(_ buffer: AVAudioPCMBuffer) {
        guard !isClosed else { return }
        if buffer.format != source {
            source = buffer.format
            converter = buffer.format == format ? nil : AVAudioConverter(from: buffer.format, to: format)
            if converter == nil, buffer.format != format {
                Task { @MainActor in if !isClosed { unsupported() } }
            }
        }
        if buffer.format == format {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
        guard let converter else { return }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, output.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: output)) }
    }
}
