import AVFoundation
import Speech

enum SpeechEngineError: LocalizedError {
    case localeUnsupported(String)
    case transcriberUnavailable
    case assetsUnsupported(String)
    case assetsNotInstalled(String)
    case noCompatibleAudioFormat

    var errorDescription: String? {
        switch self {
        case .localeUnsupported(let locale):
            "Apple Speech does not support the locale \(locale) on this Mac."
        case .transcriberUnavailable:
            "Apple SpeechTranscriber is not available on this device."
        case .assetsUnsupported(let locale):
            "The on-device speech model for \(locale) is not supported on this Mac."
        case .assetsNotInstalled(let locale):
            "The on-device speech model for \(locale) is not installed. Connect to the network so macOS can download it (System Settings > General > Language & Region > Speech)."
        case .noCompatibleAudioFormat:
            "SpeechAnalyzer reported no compatible audio format."
        }
    }
}

struct AudioChunk: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

actor SpeechEngine {
    private let requestedLocale: Locale
    private var setupTask: Task<Setup, any Error>?
    private var nextAnalyzer: Task<PreparedAnalyzer, any Error>?

    init(locale: Locale) {
        requestedLocale = locale
    }

    func prepare() async throws {
        let setup = try await ensureSetup()
        let prep = nextAnalyzer ?? startAnalyzerBuild(setup)
        nextAnalyzer = prep
        do {
            _ = try await prep.value
        } catch {
            if nextAnalyzer == prep { nextAnalyzer = nil }
            throw error
        }
    }

    func makeSession() async throws -> SpeechSession {
        let setup = try await ensureSetup()
        let prep = nextAnalyzer ?? startAnalyzerBuild(setup)
        nextAnalyzer = nil
        let prepared = try await prep.value

        let session = try await SpeechSession.start(prepared, format: setup.format)
        if nextAnalyzer == nil { nextAnalyzer = startAnalyzerBuild(setup) }
        return session
    }

    private struct Setup: Sendable {
        let locale: Locale
        let format: AVAudioFormat
    }

    private func ensureSetup() async throws -> Setup {
        let task = setupTask ?? Task { [requestedLocale] in
            try await Self.runSetup(locale: requestedLocale)
        }
        setupTask = task
        do {
            return try await task.value
        } catch {
            if setupTask == task { setupTask = nil }
            throw error
        }
    }

    private static func runSetup(locale requested: Locale) async throws -> Setup {
        guard SpeechTranscriber.isAvailable else { throw SpeechEngineError.transcriberUnavailable }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            throw SpeechEngineError.localeUnsupported(requested.identifier)
        }
        let transcriber = makeTranscriber(locale: locale)
        try await installAssetsIfNeeded(for: transcriber, locale: locale)

        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechEngineError.noCompatibleAudioFormat
        }
        return Setup(locale: locale, format: format)
    }

    private static func installAssetsIfNeeded(for transcriber: SpeechTranscriber, locale: Locale) async throws {
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed: return
        case .unsupported: throw SpeechEngineError.assetsUnsupported(locale.identifier)
        default: break
        }
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
            return
        }
        do {
            try await request.downloadAndInstall()
        } catch {
            throw SpeechEngineError.assetsNotInstalled("\(locale.identifier) (\(error.localizedDescription))")
        }
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw SpeechEngineError.assetsNotInstalled(locale.identifier)
        }
    }

    private func startAnalyzerBuild(_ setup: Setup) -> Task<PreparedAnalyzer, any Error> {
        let transcriber = Self.makeTranscriber(locale: setup.locale)
        let format = setup.format
        return Task(priority: .userInitiated) {
            let analyzer = SpeechAnalyzer(
                modules: [transcriber],
                options: .init(priority: .userInitiated, modelRetention: .lingering)
            )
            try await analyzer.prepareToAnalyze(in: format)
            return PreparedAnalyzer(analyzer: analyzer, transcriber: transcriber)
        }
    }

    private static func makeTranscriber(locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
    }
}

public enum TranscriptJoiner {
    /// Appends a finalized segment, inserting a space when neither side already has whitespace.
    public static func append(_ segment: String, to text: inout String) {
        guard !segment.isEmpty else { return }
        if let last = text.last, !last.isWhitespace, let first = segment.first, !first.isWhitespace {
            text.append(" ")
        }
        text.append(segment)
    }
}

struct PreparedAnalyzer: Sendable {
    let analyzer: SpeechAnalyzer
    let transcriber: SpeechTranscriber
}

actor SpeechSession {
    private let analyzer: SpeechAnalyzer
    nonisolated private let chunkContinuation: AsyncStream<AudioChunk>.Continuation
    private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    private let pump: Task<Void, any Error>
    private let results: Task<String, any Error>

    private init(
        analyzer: SpeechAnalyzer,
        chunkContinuation: AsyncStream<AudioChunk>.Continuation,
        inputContinuation: AsyncStream<AnalyzerInput>.Continuation,
        pump: Task<Void, any Error>,
        results: Task<String, any Error>
    ) {
        self.analyzer = analyzer
        self.chunkContinuation = chunkContinuation
        self.inputContinuation = inputContinuation
        self.pump = pump
        self.results = results
    }

    static func start(_ prepared: PreparedAnalyzer, format: AVAudioFormat) async throws -> SpeechSession {
        let (inputs, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()
        let (chunks, chunkContinuation) = AsyncStream<AudioChunk>.makeStream()

        let transcriber = prepared.transcriber
        let results = Task(priority: .userInitiated) {
            var text = ""
            for try await result in transcriber.results where result.isFinal {
                TranscriptJoiner.append(String(result.text.characters), to: &text)
            }
            return text
        }
        do {
            try await prepared.analyzer.start(inputSequence: inputs)
        } catch {
            results.cancel()
            throw error
        }

        let pump = Task(priority: .userInitiated) {
            defer { inputContinuation.finish() }
            let resampler = AudioResampler(outputFormat: format)
            for await chunk in chunks {
                for buffer in try resampler.convert(chunk.buffer) {
                    inputContinuation.yield(AnalyzerInput(buffer: buffer))
                }
            }
            for buffer in try resampler.flush() {
                inputContinuation.yield(AnalyzerInput(buffer: buffer))
            }
        }

        return SpeechSession(
            analyzer: prepared.analyzer,
            chunkContinuation: chunkContinuation,
            inputContinuation: inputContinuation,
            pump: pump,
            results: results
        )
    }

    nonisolated func append(_ chunk: AudioChunk) {
        chunkContinuation.yield(chunk)
    }

    func finish() async throws -> String {
        chunkContinuation.finish()
        do {
            try await pump.value
        } catch {
            await analyzer.cancelAndFinishNow()
            results.cancel()
            throw error
        }
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        let text = try await results.value
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        chunkContinuation.finish()
        pump.cancel()
        inputContinuation.finish()
        await analyzer.cancelAndFinishNow()
        results.cancel()
    }
}
