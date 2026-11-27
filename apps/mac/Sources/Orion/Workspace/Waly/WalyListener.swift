import AVFAudio
import AVFoundation
import Foundation
import Observation
import Speech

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
    var level: Float { get }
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
    private(set) var level: Float = 0
    private(set) var isPreparing = false

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var input: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var results: Task<Void, Never>?
    @ObservationIgnored private var finalized = ""

    func start() async throws(WalyListenerFailure) {
        cancel()
        transcript = ""
        finalized = ""
        level = 0
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw .microphoneDenied }
        guard await Self.speechAuthorized() else { throw .speechDenied }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) else { throw .unsupportedLanguage }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults], attributeOptions: [])
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                isPreparing = true
                defer { isPreparing = false }
                try await request.downloadAndInstall()
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                throw WalyListenerFailure.audio("No audio format")
            }
            let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
            try await analyzer.start(inputSequence: stream)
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
            let feed = WalyAudioFeed(from: node.outputFormat(forBus: 0), to: format, continuation: continuation) { [weak self] level in
                Task { @MainActor in self?.level = level }
            }
            node.installTap(onBus: 0, bufferSize: 4096, format: node.outputFormat(forBus: 0)) { buffer, _ in
                feed.push(buffer)
            }
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.analyzer = analyzer
            self.input = continuation
        } catch let failure as WalyListenerFailure {
            cancel()
            throw failure
        } catch {
            cancel()
            throw .audio(error.localizedDescription)
        }
    }

    func stop() async -> String {
        stopAudio()
        input?.finish()
        input = nil
        if let analyzer { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        await results?.value
        analyzer = nil
        results = nil
        level = 0
        return transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        stopAudio()
        input?.finish()
        input = nil
        results?.cancel()
        results = nil
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        level = 0
    }

    private func stopAudio() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    private static func speechAuthorized() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
}

/// Runs on the audio thread: converts microphone buffers to the analyzer's format,
/// passes them on, and reports a 0…1 loudness for the star's glow.
private final class WalyAudioFeed: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let report: @Sendable (Float) -> Void

    init(from source: AVAudioFormat, to format: AVAudioFormat,
         continuation: AsyncStream<AnalyzerInput>.Continuation, report: @escaping @Sendable (Float) -> Void) {
        converter = source == format ? nil : AVAudioConverter(from: source, to: format)
        self.format = format
        self.continuation = continuation
        self.report = report
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        report(Self.level(buffer))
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

    /// Root-mean-square of the first channel, mapped so normal speech sits around 0.5.
    static func level(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        return min(1, rms * 8)
    }
}
