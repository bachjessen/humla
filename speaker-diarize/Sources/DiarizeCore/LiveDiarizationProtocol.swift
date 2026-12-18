import Foundation

/// Wire protocol for provisional live speaker diarization.
///
/// Audio is ordered, 16 kHz mono, signed 16-bit little-endian PCM.
/// Each message contains at most one second of audio.
public enum LiveDiarizationRequest: Equatable {
    case start
    case audio(sequence: Int, pcm: Data)
    case finish
    case reset

    public static let maxSamples = 16_000

    public static func parse(_ line: String) throws -> Self {
        guard let object = try JSONSerialization.jsonObject(
            with: Data(line.utf8)
        ) as? [String: Any],
              let operation = object["op"] as? String else {
            throw LiveDiarizationError.invalidRequest
        }

        switch operation {
        case "start":
            return .start

        case "reset":
            return .reset

        case "finish":
            return .finish

        case "audio":
            guard let number = object["sequence"] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue.isFinite,
                  number.doubleValue >= 0,
                  number.doubleValue < 1_000_000_000,
                  number.doubleValue.rounded() == number.doubleValue,
                  let encoded = object["pcm"] as? String,
                  encoded.utf8.count <= 44_000,
                  let pcm = Data(base64Encoded: encoded),
                  !pcm.isEmpty,
                  pcm.count.isMultiple(of: 2),
                  pcm.count <= maxSamples * 2 else {
                throw LiveDiarizationError.invalidAudio
            }

            return .audio(sequence: number.intValue, pcm: pcm)

        default:
            throw LiveDiarizationError.invalidRequest
        }
    }
}

public enum LiveDiarizationError: Error, Equatable {
    case invalidRequest
    case invalidAudio
    case invalidState
    case outOfOrder
}

/// Validates session lifecycle and contiguous audio delivery.
///
/// A rejected request never advances the sequence counter.
public struct LiveDiarizationSession {
    public private(set) var active = false
    public private(set) var nextSequence = 0
    public private(set) var samplesReceived = 0

    public init() {}

    public mutating func accept(
        _ request: LiveDiarizationRequest
    ) throws {
        switch request {
        case .start:
            guard !active else {
                throw LiveDiarizationError.invalidState
            }
            active = true
            nextSequence = 0
            samplesReceived = 0

        case let .audio(sequence, pcm):
            guard active else {
                throw LiveDiarizationError.invalidState
            }
            guard sequence == nextSequence else {
                throw LiveDiarizationError.outOfOrder
            }
            guard !pcm.isEmpty,
                  pcm.count.isMultiple(of: 2),
                  pcm.count <= LiveDiarizationRequest.maxSamples * 2 else {
                throw LiveDiarizationError.invalidAudio
            }
            nextSequence += 1
            samplesReceived += pcm.count / 2

        case .finish:
            guard active else {
                throw LiveDiarizationError.invalidState
            }
            active = false

        case .reset:
            active = false
            nextSequence = 0
            samplesReceived = 0
        }
    }
}
