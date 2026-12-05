import AVFoundation
import os

enum MicCaptureError: Error, LocalizedError {
    case noInputDevice

    var errorDescription: String? {
        switch self {
        case .noInputDevice: "No audio input device is available."
        }
    }
}

@MainActor
final class MicCapture {
    private static let tapBufferFrames: AVAudioFrameCount = 1024

    private let engine = AVAudioEngine()
    private var sink: SpeechSession?
    private var configurationObserver: (any NSObjectProtocol)?
    /// Called when the mic stops on its own after failing to restart on an audio device change.
    var onFailure: (any Error) -> Void = { _ in }

    init() {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleConfigurationChange() }
        }
    }

    isolated deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    func start(sink: SpeechSession) throws {
        engine.inputNode.removeTap(onBus: 0)
        self.sink = sink
        do {
            try installTapAndStart(sink: sink)
        } catch {
            self.sink = nil
            throw error
        }
    }

    func stop() {
        guard sink != nil else { return }
        engine.inputNode.removeTap(onBus: 0)
        sink = nil
        engine.stop()
    }

    private func installTapAndStart(sink: SpeechSession) throws {
        let input = engine.inputNode
        let deviceFormat = input.outputFormat(forBus: 0)
        guard deviceFormat.sampleRate > 0, deviceFormat.channelCount > 0 else {
            throw MicCaptureError.noInputDevice
        }
        input.installTap(onBus: 0, bufferSize: Self.tapBufferFrames, format: nil, block: Self.makeTapBlock(sink: sink))
        engine.prepare()
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                input.removeTap(onBus: 0)
                throw error
            }
        }
    }

    private func handleConfigurationChange() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()
        guard let sink else { return }
        do {
            try installTapAndStart(sink: sink)
            Logger.dictation.notice("audio configuration changed; tap reinstalled")
        } catch {
            Logger.dictation.error("audio configuration changed; restart failed: \(error.localizedDescription, privacy: .public)")
            self.sink = nil
            onFailure(error)
        }
    }

    nonisolated private static func makeTapBlock(sink: SpeechSession) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in
            guard let copy = copy(buffer) else { return }
            sink.append(AudioChunk(buffer: copy))
        }
    }

    nonisolated private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength)
        else { return nil }
        copy.frameLength = buffer.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffer.audioBufferList))
        let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, destination) {
            guard let fromData = from.mData, let toData = to.mData else { return nil }
            memcpy(toData, fromData, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return copy
    }
}
