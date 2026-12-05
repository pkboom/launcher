import AVFoundation
import os
import Speech

public enum DictationError: Error, LocalizedError {
    case microphoneDenied
    /// A later `start()`, `stop()` or `cancel()` ran while this call was waiting; its result is void.
    case superseded

    public var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            "Launcher has no microphone access. Allow it in System Settings > Privacy & Security > Microphone."
        case .superseded:
            "Dictation was cancelled."
        }
    }
}

extension Logger {
    static let dictation = Logger(subsystem: "local.launcher.Launcher", category: "dictation")
}

/// Click-to-start, click-to-stop dictation: `start()` opens the mic, `stop()` returns the text.
@MainActor
public final class Dictation {
    private let engine: SpeechEngine
    private let capture = MicCapture()
    private var session: SpeechSession?
    private var finishing: SpeechSession?
    private var generation = 0
    /// Called when recording ends on its own.
    public var onFailure: (any Error) -> Void = { _ in }

    public init(locale: Locale) {
        engine = SpeechEngine(locale: locale)
        capture.onFailure = { [weak self] error in
            self?.cancel()
            self?.onFailure(error)
        }
    }

    /// Loads the speech model in the background. A failure is only logged; `start()` retries and reports it.
    public func prepare() {
        Task { [engine] in
            do {
                try await engine.prepare()
            } catch {
                Logger.dictation.error("prepare failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// True when `requestPermissions()` would show a system dialog.
    public static var needsPermissionPrompt: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
            || SFSpeechRecognizer.authorizationStatus() == .notDetermined
    }

    /// Asks for microphone and speech recognition access. `start()` checks the result.
    /// `nonisolated` because macOS calls the authorization handler on a background queue, where a
    /// MainActor-isolated closure traps.
    nonisolated public static func requestPermissions() async {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            _ = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
    }

    /// Opens a session and starts the mic. Throws `DictationError.superseded` if another call ran meanwhile.
    public func start() async throws {
        cancel()
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw DictationError.microphoneDenied
        }
        let token = generation
        let session: SpeechSession
        do {
            session = try await engine.makeSession()
        } catch {
            throw token == generation ? error : DictationError.superseded
        }
        guard token == generation else {
            await session.cancel()
            throw DictationError.superseded
        }
        do {
            try capture.start(sink: session)
        } catch {
            await session.cancel()
            throw error
        }
        self.session = session
    }

    /// Stops the mic and returns the transcript ("" when nothing was recording).
    /// Throws `DictationError.superseded` if another call ran meanwhile.
    public func stop() async throws -> String {
        guard let session = takeSession() else { return "" }
        finishing = session
        defer { if finishing === session { finishing = nil } }
        let token = generation
        let text: String
        do {
            text = try await session.finish()
        } catch {
            throw token == generation ? error : DictationError.superseded
        }
        guard token == generation else { throw DictationError.superseded }
        return text
    }

    /// Stops the mic and discards the recording.
    public func cancel() {
        for session in [takeSession(), finishing].compactMap({ $0 }) {
            Task { await session.cancel() }
        }
        finishing = nil
    }

    private func takeSession() -> SpeechSession? {
        generation += 1
        defer { session = nil }
        if session != nil { capture.stop() }
        return session
    }
}
