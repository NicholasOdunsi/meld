import AVFAudio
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
}

/// Waly's ears: the microphone fed into Apple's on-device SpeechAnalyzer.
/// Volatile results give live text; stop() finalises and returns the whole transcript.
@MainActor @Observable
final class WalyListener: WalyListening {
    private(set) var transcript = ""
    private(set) var isPreparing = false

    @ObservationIgnored private var microphone: WalyMicrophone?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var input: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var results: Task<Void, Never>?
    @ObservationIgnored private var finalized = ""
    @ObservationIgnored private var generation = 0
    /// The stop in progress, so a second stop waits for it instead of tearing down twice.
    @ObservationIgnored private var stopping: Task<String, Never>?

    func start() async throws(WalyListenerFailure) {
        cancel()
        generation += 1
        let session = generation
        transcript = ""
        finalized = ""
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw .microphoneDenied }
        guard session == generation else { return }
        guard await Self.speechAuthorized() else { throw .speechDenied }
        guard session == generation else { return }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { throw .unsupportedLanguage }
        guard session == generation else { return }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults], attributeOptions: [])
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                isPreparing = true
                defer { isPreparing = false }
                try await request.downloadAndInstall()
            }
            guard session == generation else { return }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw WalyListenerFailure.audio("No audio format")
            }
            guard session == generation else { return }
            let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            try await analyzer.start(inputSequence: stream)
            guard session == generation else {
                continuation.finish()
                await analyzer.cancelAndFinishNow()
                return
            }
            self.analyzer = analyzer
            input = continuation
            results = Task { [weak self] in
                do {
                    for try await result in transcriber.results {
                        let text = String(result.text.characters)
                        guard let self else { return }
                        if result.isFinal {
                            self.finalized += text
                            self.transcript = self.finalized
                        } else {
                            self.transcript = self.finalized + text
                        }
                    }
                } catch {
                    // Cancelled or finished; the transcript so far stands.
                }
            }
            let engine = AVAudioEngine()
            let node = engine.inputNode
            let micFormat = node.outputFormat(forBus: 0)
            guard micFormat.sampleRate > 0, micFormat.channelCount > 0 else { throw WalyListenerFailure.audio("No microphone") }
            guard let feed = WalyAudioFeed(from: micFormat, to: format, continuation: continuation) else {
                throw WalyListenerFailure.audio("Unsupported microphone format")
            }
            Self.installTap(on: node, format: micFormat, feed: feed)
            microphone = WalyMicrophone(engine: engine, feed: feed)
            engine.prepare()
            try engine.start()
        } catch let failure as WalyListenerFailure {
            if session == generation { cancel() }
            throw failure
        } catch {
            if session == generation { cancel() }
            if session != generation { return }
            throw .audio(error.localizedDescription)
        }
    }

    /// Safe to call at any time and any number of times: with nothing open it just returns the
    /// transcript, and a stop while another is finishing waits for that one.
    func stop() async -> String {
        if let stopping { return await stopping.value }
        generation += 1 // A start still opening the microphone gives up instead of opening it after this.
        stopAudio()
        input?.finish()
        input = nil
        let finishing = analyzer, reading = results
        guard finishing != nil || reading != nil else { return trimmedTranscript }
        // The speech engine can wait forever for a last result when the microphone stopped before
        // any sound arrived (two quick taps). Give it a few seconds, then stop it and keep what was heard.
        let task = Task { [weak self] () -> String in
            await Self.finish(within: .seconds(3)) {
                if let finishing { try? await finishing.finalizeAndFinishThroughEndOfInput() }
                await reading?.value
            } giveUp: {
                reading?.cancel()
                if let finishing { Task { await finishing.cancelAndFinishNow() } }
            }
            return self?.trimmedTranscript ?? ""
        }
        stopping = task
        let text = await task.value
        // A cancel or a new start during the wait owns these now; only clear what this stop finished.
        if stopping == task { stopping = nil }
        if let finishing, analyzer === finishing { analyzer = nil }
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
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        isPreparing = false
        stopping = nil // Its analyzer was cancelled above, so it returns on its own.
    }

    private func stopAudio() {
        microphone?.shutDown()
        microphone = nil
    }

    /// Nonisolated so the tap closure is not inferred @MainActor (it runs on the audio thread).
    /// The closure holds only the feed, never the listener, so nothing it touches is main-actor state.
    private nonisolated static func installTap(on node: AVAudioInputNode, format: AVAudioFormat, feed: WalyAudioFeed) {
        node.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable buffer, _ in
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

/// One open microphone: the engine and the feed its tap pushes into.
@MainActor
final class WalyMicrophone {
    private var engine: (any WalyAudioEngine)?
    private let feed: WalyAudioFeed

    init(engine: any WalyAudioEngine, feed: WalyAudioFeed) {
        self.engine = engine
        self.feed = feed
    }

    /// Closes the microphone; later calls do nothing.
    ///
    /// The order matters. Removing the tap while the engine is still running makes AVAudioEngine
    /// rewire its graph under the live audio thread, and stopping it straight after can leave that
    /// thread calling an input callback that is already gone (Orion 1.0.56 crashed at address 0 on
    /// com.apple.audio.IOThread.client this way). So: drop late buffers, stop the engine, which
    /// waits for the audio cycle in flight to end, and only then remove the tap.
    func shutDown() {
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
    private let converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let closed = Atomic<Bool>(false)

    init?(from source: AVAudioFormat, to format: AVAudioFormat,
          continuation: AsyncStream<AnalyzerInput>.Continuation) {
        if source == format {
            converter = nil
        } else if let made = AVAudioConverter(from: source, to: format) {
            converter = made
        } else {
            return nil
        }
        self.format = format
        self.continuation = continuation
    }

    var isClosed: Bool { closed.load(ordering: .acquiring) }

    func close() { closed.store(true, ordering: .releasing) }

    func push(_ buffer: AVAudioPCMBuffer) {
        guard !isClosed else { return }
        guard let converter else {
            continuation.yield(AnalyzerInput(buffer: buffer))
            return
        }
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
