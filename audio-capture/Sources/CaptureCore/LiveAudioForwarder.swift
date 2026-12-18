import Foundation

/// Optional background forwarding of ordered PCM16 audio.
///
/// The producer only enqueues. The consumer runs on a dedicated
/// serial queue and never executes on the audio-capture callback.
public final class LiveAudioForwarder: @unchecked Sendable {
    private let audio: LiveAudioQueue
    private let wake = DispatchSemaphore(value: 0)
    private let worker = DispatchQueue(label: "humla.live-diarization.audio")
    private let send: @Sendable (Data) -> Bool

    private let lock = NSLock()
    private var stopped = false

    public init(
        capacity: Int = LiveAudioQueue.defaultCapacity,
        send: @escaping @Sendable (Data) -> Bool
    ) {
        self.audio = LiveAudioQueue(capacity: capacity)
        self.send = send

        worker.async { [self] in
            consume()
        }
    }

    /// Called by the audio producer. Never performs transport I/O.
    @discardableResult
    public func offer(_ pcm: Data) -> LiveAudioQueue.OfferResult {
        lock.lock()
        defer { lock.unlock() }

        guard !stopped else {
            return .rejected(.closed)
        }

        let result = audio.offer(pcm)

        switch result {
        case .accepted:
            wake.signal()

        case .rejected:
            stopped = true
            audio.close()
            wake.signal()
        }

        return result
    }

    /// Stop accepting audio and discard queued data.
    ///
    /// Does not wait for an in-progress transport operation.
    public func stop() {
        lock.lock()
        stopped = true
        audio.close()
        lock.unlock()

        wake.signal()
    }

    public var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func consume() {
        while true {
            wake.wait()

            lock.lock()
            let shouldStop = stopped
            lock.unlock()

            if shouldStop {
                return
            }

            guard let pcm = audio.take() else {
                continue
            }

            if !send(pcm) {
                stop()
                return
            }
        }
    }
}
