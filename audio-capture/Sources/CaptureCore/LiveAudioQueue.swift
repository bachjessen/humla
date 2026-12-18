import Foundation

/// Bounded FIFO for optional live diarization audio.
///
/// Overflow permanently disables this session. Audio must never be
/// silently discarded while the consumer continues with stale state.
public final class LiveAudioQueue: @unchecked Sendable {
    public enum Failure: Equatable {
        case overflow
        case closed
    }

    public enum OfferResult: Equatable {
        case accepted
        case rejected(Failure)
    }

    public static let defaultCapacity = 64 * 1024

    private let lock = NSLock()
    private let capacity: Int

    private var pending: [Data] = []
    private var bytes = 0
    private var failure: Failure?

    public init(capacity: Int = LiveAudioQueue.defaultCapacity) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    /// Called by the capture producer.
    /// Never waits for the consumer or performs audio processing.
    @discardableResult
    public func offer(_ audio: Data) -> OfferResult {
        lock.lock()
        defer { lock.unlock() }

        if let failure {
            return .rejected(failure)
        }

        guard !audio.isEmpty,
              audio.count.isMultiple(of: 2),
              audio.count <= capacity - bytes else {
            failure = .overflow
            pending.removeAll()
            bytes = 0
            return .rejected(.overflow)
        }

        pending.append(audio)
        bytes += audio.count
        return .accepted
    }

    /// Called by the background consumer.
    public func take() -> Data? {
        lock.lock()
        defer { lock.unlock() }

        guard failure == nil, !pending.isEmpty else {
            return nil
        }

        let audio = pending.removeFirst()
        bytes -= audio.count
        return audio
    }

    /// Permanently closes the current session.
    public func close() {
        lock.lock()
        defer { lock.unlock() }

        failure = .closed
        pending.removeAll()
        bytes = 0
    }

    public var failed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failure != nil
    }

    public var queuedBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }
}
