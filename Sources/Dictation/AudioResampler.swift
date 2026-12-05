import AVFoundation

enum AudioResamplerError: Error {
    case cannotCreateConverter(from: String, to: String)
    case cannotAllocateBuffer
    case conversionFailed(String)
}

final class AudioResampler {
    private let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?

    private static let slackFrames: AVAudioFrameCount = 1024

    init(outputFormat: AVAudioFormat) {
        self.outputFormat = outputFormat
    }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> [AVAudioPCMBuffer] {
        var output: [AVAudioPCMBuffer] = []
        if let current = converter, current.inputFormat != buffer.format {
            converter = nil
            output += try run(current, input: nil, endOfStream: true)
        }
        let active = try converter ?? makeConverter(from: buffer.format)
        output += try run(active, input: buffer, endOfStream: false)
        return output
    }

    func flush() throws -> [AVAudioPCMBuffer] {
        guard let current = converter else { return [] }
        converter = nil
        return try run(current, input: nil, endOfStream: true)
    }

    private func makeConverter(from inputFormat: AVAudioFormat) throws -> AVAudioConverter {
        guard let made = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            throw AudioResamplerError.cannotCreateConverter(from: "\(inputFormat)", to: "\(outputFormat)")
        }
        if inputFormat.channelCount > outputFormat.channelCount {
            made.downmix = true
        }
        converter = made
        return made
    }

    private func run(_ converter: AVAudioConverter, input: AVAudioPCMBuffer?, endOfStream: Bool) throws -> [AVAudioPCMBuffer] {
        let ratio = outputFormat.sampleRate / converter.inputFormat.sampleRate
        let expected = (Double(input?.frameLength ?? 0) * ratio).rounded(.up)
        let capacity = AVAudioFrameCount(expected) + Self.slackFrames
        let feed = InputFeed(input)
        var output: [AVAudioPCMBuffer] = []

        while true {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
                throw AudioResamplerError.cannotAllocateBuffer
            }
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error) { _, inputStatus in
                if let next = feed.take() {
                    inputStatus.pointee = .haveData
                    return next
                }
                inputStatus.pointee = endOfStream ? .endOfStream : .noDataNow
                return nil
            }
            if buffer.frameLength > 0 {
                output.append(buffer)
            }
            switch status {
            case .haveData where buffer.frameLength > 0:
                continue
            case .error:
                throw AudioResamplerError.conversionFailed(error?.localizedDescription ?? "unknown error")
            default:
                return output
            }
        }
    }
}

/// The SDK marks `AVAudioConverter`'s input block `@Sendable`, but it runs synchronously on the calling
/// thread, so this box is never accessed concurrently.
private final class InputFeed: @unchecked Sendable {
    private var pending: AVAudioPCMBuffer?

    init(_ buffer: AVAudioPCMBuffer?) {
        pending = buffer
    }

    func take() -> AVAudioPCMBuffer? {
        defer { pending = nil }
        return pending
    }
}
