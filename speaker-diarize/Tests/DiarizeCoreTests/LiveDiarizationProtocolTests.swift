import Foundation
import Testing
@testable import DiarizeCore

@Test func liveSessionAcceptsOrderedAudio() throws {
    var session = LiveDiarizationSession()
    try session.accept(.start)
    try session.accept(.audio(sequence: 0, pcm: Data(count: 320)))
    try session.accept(.audio(sequence: 1, pcm: Data(count: 640)))

    #expect(session.nextSequence == 2)
    #expect(session.samplesReceived == 480)

    try session.accept(.finish)
    #expect(!session.active)
}

@Test func liveSessionRejectsOutOfOrderAudio() throws {
    var session = LiveDiarizationSession()
    try session.accept(.start)

    #expect(throws: LiveDiarizationError.outOfOrder) {
        try session.accept(.audio(sequence: 1, pcm: Data(count: 320)))
    }

    #expect(session.nextSequence == 0)
    #expect(session.samplesReceived == 0)
}

@Test func liveSessionResetsBetweenRecordings() throws {
    var session = LiveDiarizationSession()
    try session.accept(.start)
    try session.accept(.audio(sequence: 0, pcm: Data(count: 320)))
    try session.accept(.reset)

    #expect(!session.active)
    #expect(session.nextSequence == 0)
    #expect(session.samplesReceived == 0)

    try session.accept(.start)
    try session.accept(.audio(sequence: 0, pcm: Data(count: 320)))
    #expect(session.nextSequence == 1)
}

@Test func liveSessionRejectsInvalidLifecycle() throws {
    var session = LiveDiarizationSession()

    #expect(throws: LiveDiarizationError.invalidState) {
        try session.accept(.finish)
    }

    try session.accept(.start)

    #expect(throws: LiveDiarizationError.invalidState) {
        try session.accept(.start)
    }
}

@Test func liveProtocolRejectsMalformedAudio() {
    for line in [
        "{}",
        #"{"op":"audio","sequence":0,"pcm":"!!!"}"#,
        #"{"op":"audio","sequence":true,"pcm":"AAAA"}"#,
        #"{"op":"audio","sequence":-1,"pcm":"AAAA"}"#,
        #"{"op":"audio","sequence":0,"pcm":"AA=="}"#,
        #"{"op":"unknown"}"#
    ] {
        #expect(throws: (any Error).self) {
            try LiveDiarizationRequest.parse(line)
        }
    }
}

@Test func liveProtocolAcceptsValidAudio() throws {
    let pcm = Data(count: 320)
    let line = """
    {"op":"audio","sequence":0,"pcm":"\(pcm.base64EncodedString())"}
    """

    let request = try LiveDiarizationRequest.parse(line)

    #expect(request == .audio(sequence: 0, pcm: pcm))
}

@Test func liveProtocolEnforcesAudioLimit() throws {
    let maximum = Data(count: 32_000)
    let tooLarge = Data(count: 32_002)

    var session = LiveDiarizationSession()
    try session.accept(.start)
    try session.accept(.audio(sequence: 0, pcm: maximum))

    #expect(throws: LiveDiarizationError.invalidAudio) {
        try session.accept(.audio(sequence: 1, pcm: tooLarge))
    }

    #expect(session.nextSequence == 1)
}
