import Foundation
import Testing
@testable import CaptureCore

@Test func liveAudioPreservesFIFOOrder() {
    let queue = LiveAudioQueue(capacity: 16)

    let first = Data([1, 2])
    let second = Data([3, 4])
    let third = Data([5, 6])

    #expect(queue.offer(first) == .accepted)
    #expect(queue.offer(second) == .accepted)
    #expect(queue.offer(third) == .accepted)

    #expect(queue.take() == first)
    #expect(queue.take() == second)
    #expect(queue.take() == third)
    #expect(queue.take() == nil)
    #expect(queue.queuedBytes == 0)
}

@Test func liveAudioEnforcesCapacity() {
    let queue = LiveAudioQueue(capacity: 8)

    #expect(queue.offer(Data(count: 8)) == .accepted)
    #expect(queue.queuedBytes == 8)

    #expect(
        queue.offer(Data(count: 2)) == .rejected(.overflow)
    )

    #expect(queue.failed)
    #expect(queue.queuedBytes == 0)
    #expect(queue.take() == nil)
}

@Test func liveAudioNeverContinuesAfterOverflow() {
    let queue = LiveAudioQueue(capacity: 4)

    #expect(queue.offer(Data(count: 6)) == .rejected(.overflow))
    #expect(queue.offer(Data(count: 2)) == .rejected(.overflow))
    #expect(queue.take() == nil)
}

@Test func liveAudioRejectsInvalidPCM() {
    let queue = LiveAudioQueue()

    #expect(queue.offer(Data([1])) == .rejected(.overflow))
    #expect(queue.failed)

    let emptyQueue = LiveAudioQueue()

    #expect(emptyQueue.offer(Data()) == .rejected(.overflow))
    #expect(emptyQueue.failed)
}

@Test func liveAudioClosesSafely() {
    let queue = LiveAudioQueue()

    #expect(queue.offer(Data(count: 320)) == .accepted)

    queue.close()

    #expect(queue.failed)
    #expect(queue.queuedBytes == 0)
    #expect(queue.take() == nil)

    #expect(
        queue.offer(Data(count: 320)) == .rejected(.closed)
    )
}

@Test func liveAudioAllowsExactCapacity() {
    let queue = LiveAudioQueue(capacity: 64 * 1024)

    #expect(queue.offer(Data(count: 32 * 1024)) == .accepted)
    #expect(queue.offer(Data(count: 32 * 1024)) == .accepted)
    #expect(queue.queuedBytes == 64 * 1024)
    #expect(!queue.failed)
}


@Test func liveAudioCannotRestartWithoutExplicitReset() {
    let queue = LiveAudioQueue(capacity: 1024)

    #expect(queue.offer(Data(count: 320)) == .accepted)

    queue.close()

    for _ in 0..<100 {
        #expect(
            queue.offer(Data(count: 320)) == .rejected(.closed)
        )
        #expect(queue.take() == nil)
    }

    #expect(queue.queuedBytes == 0)

    let nextSession = LiveAudioQueue(capacity: 1024)

    #expect(nextSession.offer(Data(count: 320)) == .accepted)
    #expect(nextSession.take() == Data(count: 320))
}


@Test func liveForwarderDeliversAudio() {
    let received = LockedAudio()
    let delivered = DispatchSemaphore(value: 0)

    let forwarder = LiveAudioForwarder { pcm in
        received.append(pcm)
        delivered.signal()
        return true
    }

    #expect(forwarder.offer(Data([1, 2])) == .accepted)
    #expect(forwarder.offer(Data([3, 4])) == .accepted)

    #expect(delivered.wait(timeout: .now() + 5) == .success)
    #expect(delivered.wait(timeout: .now() + 5) == .success)

    #expect(received.snapshot() == [
        Data([1, 2]),
        Data([3, 4]),
    ])

    forwarder.stop()
}

@Test func liveForwarderStopsAfterTransportFailure() {
    let attempted = DispatchSemaphore(value: 0)
    let forwarder = LiveAudioForwarder { _ in
        attempted.signal()
        return false
    }

    #expect(forwarder.offer(Data([1, 2])) == .accepted)
    #expect(attempted.wait(timeout: .now() + 5) == .success)

    // The consumer signals before it marks the forwarder stopped.
    // Wait for that state with a bounded deadline.
    let deadline = Date().addingTimeInterval(5)
    while !forwarder.isStopped && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.001)
    }

    #expect(forwarder.isStopped)
    #expect(
        forwarder.offer(Data([3, 4])) == .rejected(.closed)
    )
}

private final class LockedAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Data] = []

    func append(_ data: Data) {
        lock.lock()
        values.append(data)
        lock.unlock()
    }

    func snapshot() -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}


@Test func liveForwarderShutdownDoesNotWaitForBlockedConsumer() {
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let exited = DispatchSemaphore(value: 0)

    let forwarder = LiveAudioForwarder(capacity: 1024) { _ in
        entered.signal()
        defer { exited.signal() }
        _ = release.wait(timeout: .now() + 5)
        return true
    }

    #expect(forwarder.offer(Data(count: 320)) == .accepted)
    #expect(entered.wait(timeout: .now() + 5) == .success)

    let started = DispatchTime.now().uptimeNanoseconds
    forwarder.stop()
    let elapsed = DispatchTime.now().uptimeNanoseconds - started

    // Shutdown must not wait for the blocked transport.
    #expect(elapsed < 100_000_000)

    #expect(forwarder.isStopped)
    #expect(
        forwarder.offer(Data(count: 320)) == .rejected(.closed)
    )

    release.signal()
    #expect(exited.wait(timeout: .now() + 5) == .success)
}
