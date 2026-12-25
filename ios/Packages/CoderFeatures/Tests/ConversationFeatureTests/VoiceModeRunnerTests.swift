import CoderAPI
import CoderModels
import CoderTestSupport
import CoderVoice
import Foundation
import Observation
import Testing
@testable import ConversationFeature

/// Holds each send on its own gate, in arrival order, until `open(index, ok)`.
final class SendGates: @unchecked Sendable {
    private let lock = NSLock()
    private var waiters: [Int: CheckedContinuation<Bool, Never>] = [:]
    private var results: [Int: Bool] = [:]
    private var arrivals = 0

    var requests: Int { lock.withLock { arrivals } }
    var waiting: Int { lock.withLock { waiters.count } }

    func wait() async -> Bool {
        await withCheckedContinuation { continuation in
            lock.withLock {
                let index = arrivals
                arrivals += 1
                if let result = results[index] { continuation.resume(returning: result) } else { waiters[index] = continuation }
            }
        }
    }

    func open(_ index: Int, _ ok: Bool) {
        let waiter = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            results[index] = ok
            return waiters.removeValue(forKey: index)
        }
        waiter?.resume(returning: ok)
    }
}

/// Counts recordings; with `firstEnds`, the first ends by itself after one
/// transcript, as AudioFeed's does on a call or a route change.
final class CountingEngine: DictationEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var started = 0
    private var running = 0
    let firstEnds: Bool

    init(firstEnds: Bool) { self.firstEnds = firstEnds }

    var records: Int { lock.withLock { started } }
    var live: Int { lock.withLock { running } }

    func isSupported() async -> Bool { true }
    var usesMicrophone: Bool { false }

    func record() -> AsyncThrowingStream<DictationEvent, any Error> {
        let number = lock.withLock { started += 1; running += 1; return started }
        return AsyncThrowingStream { events in
            events.onTermination = { _ in self.lock.withLock { self.running -= 1 } }
            events.yield(.recording)
            if number == 1 && firstEnds {
                events.yield(.transcript("Run the tests"))
                events.finish()
            }
        }
    }
}

/// Voice mode's runner with the real composer: which result settles which
/// send, and when the mic is on.
@MainActor
@Suite struct VoiceModeRunnerTests {
    func composer(_ fixture: ComposerFixture, gates: SendGates) -> ComposerModel {
        var service = fixture.composer.service
        service.sendMessage = { _ in
            if !(await gates.wait()) { throw APIError.http(status: 500, response: nil, body: nil) }
            return nil
        }
        return ComposerModel(conversation: fixture.conversation, service: service, cache: fixture.cache, currentUserID: ownerID, drafts: fixture.drafts)
    }

    func voiceMode(
        _ composer: ComposerModel,
        _ fixture: ComposerFixture,
        engine: any DictationEngine = ScriptedDictationEngine(scripts: PromptQueue([""]), wordInterval: .milliseconds(1)),
        speech: any SpeechOutput = RecordingSpeech(),
        audio: VoiceModeAudio = RecordingAudio().audio
    ) -> VoiceModeModel {
        VoiceModeModel(
            composer: composer,
            conversation: fixture.conversation,
            engine: engine,
            speech: speech,
            settings: VoiceSettings(sendAfterPause: .oneSecond),
            context: ToolPresentationContext(),
            audio: audio
        )
    }

    func settle() async throws { try await Task.sleep(for: .milliseconds(200)) }

    @Test func aLateSuccessAfterAReadingKeepsTheRefusedNewerSendsRetry() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let composer = composer(fixture, gates: gates)
        let model = voiceMode(composer, fixture)
        model.previewHeard("Run the tests")
        try await fixture.until { gates.waiting == 1 }
        model.previewTurnEnded(answer: ["Working on it."], question: nil)
        try await fixture.until { model.machine.phase == .listening }
        // The composer refuses it while the first is in flight.
        model.previewHeard("Also run the linter")
        #expect(model.machine.sendFailed)
        #expect(!composer.canTakeShare)
        gates.open(0, true)
        try await fixture.until { !composer.isSubmissionPending }
        #expect(composer.canTakeShare)
        try await settle()
        #expect(model.machine.canRetry)
        model.retry()
        try await fixture.until { gates.waiting == 1 }
        #expect(gates.requests == 2)
        gates.open(1, true)
        try await fixture.until { !composer.isSubmissionPending }
    }

    @Test func aLateSuccessAfterTheTimeoutKeepsTheRefusedNewerSendsRetry() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let composer = composer(fixture, gates: gates)
        let model = voiceMode(composer, fixture)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await Task.sleep(for: .milliseconds(300))
        model.previewHeard("Run the tests")
        try await fixture.until { gates.waiting == 1 }
        let start = ContinuousClock.now
        while model.machine.phase == .sending, start.duration(to: .now) < .seconds(45) {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.machine.sendFailed)
        model.previewHeard("Also run the linter")
        gates.open(0, true)
        try await fixture.until { !composer.isSubmissionPending }
        try await settle()
        #expect(model.machine.canRetry)
        model.retry()
        try await fixture.until { gates.waiting == 1 }
        #expect(gates.requests == 2)
        gates.open(1, true)
        try await fixture.until { !composer.isSubmissionPending }
    }

    @Test func anEarlierSendsResultInTheResumeGapLeavesTheNewerSendRetriable() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let composer = composer(fixture, gates: gates)
        let model = voiceMode(composer, fixture)
        model.previewHeard("Run the tests")
        try await fixture.until { gates.waiting == 1 }
        model.previewTurnEnded(answer: ["Working on it."], question: nil)
        try await fixture.until { model.machine.phase == .listening }
        // Runs inside the first request's `defer`, before voice mode's
        // continuation of it resumes.
        withObservationTracking { _ = composer.isSubmissionPending } onChange: {
            Task { @MainActor in model.previewHeard("Also run the linter") }
        }
        gates.open(0, true)
        try await fixture.until { gates.waiting == 1 }
        try await settle()
        #expect(model.machine.phase == .sending)
        gates.open(1, false)
        try await fixture.until { !composer.isSubmissionPending }
        try await settle()
        #expect(model.machine.canRetry)
        model.retry()
        try await fixture.until { gates.waiting == 1 }
        #expect(gates.requests == 3)
        gates.open(2, true)
        try await fixture.until { !composer.isSubmissionPending }
    }

    @Test func aRetryInTheResumeGapDoesNotSendTheMessageAgain() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let composer = composer(fixture, gates: gates)
        let model = voiceMode(composer, fixture)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await Task.sleep(for: .milliseconds(300))
        model.previewHeard("Run the tests")
        try await fixture.until { gates.waiting == 1 }
        let start = ContinuousClock.now
        while model.machine.phase == .sending, start.duration(to: .now) < .seconds(45) {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.machine.sendFailed)
        // A Retry tap that runs after the request went through, before
        // voice mode's continuation of it.
        withObservationTracking { _ = composer.isSubmissionPending } onChange: {
            Task { @MainActor in model.retry() }
        }
        gates.open(0, true)
        try await fixture.until { !composer.isSubmissionPending }
        try await settle()
        #expect(gates.requests == 1)
        #expect(!model.machine.sendFailed)
        gates.open(1, true)
    }

    @Test func whatWasHeardBeforeTheRecordingEndedSendsWithoutRestartingTheMic() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let engine = CountingEngine(firstEnds: true)
        let model = voiceMode(fixture.composer, fixture, engine: engine)
        let run = Task { await model.run() }
        defer { run.cancel() }
        try await fixture.until { model.machine.isMuted }
        for _ in 0..<300 where fixture.server.calls.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try await settle()
        #expect(fixture.server.calls.count == 1)
        #expect(model.machine.isMuted)
        #expect(engine.records == 1)
        #expect(engine.live == 0)
    }

    @Test func aSecondRunsFailedAudioStartStopsTheFirstRunsMic() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let engine = CountingEngine(firstEnds: false)
        var begins = 0
        let audio = VoiceModeAudio(begin: { _ in
            begins += 1
            if begins == 2 { throw DictationFailure.failed }
        }, end: {}, earcon: {})
        let model = voiceMode(fixture.composer, fixture, engine: engine, audio: audio)
        let first = Task { await model.run() }
        defer { first.cancel() }
        try await fixture.until { engine.live == 1 }
        let second = Task { await model.run() }
        defer { second.cancel() }
        try await fixture.until { model.machine.isMuted }
        try await settle()
        #expect(model.machine.micFailure == .failed)
        #expect(engine.live == 0)
    }

    @Test func aRetryDuringAReadingStopsTheReading() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let gates = SendGates()
        let composer = composer(fixture, gates: gates)
        let speech = StuckSpeech()
        let model = voiceMode(composer, fixture, speech: speech)
        model.previewHeard("Run the tests")
        try await fixture.until { gates.waiting == 1 }
        gates.open(0, false)
        try await fixture.until { model.machine.sendFailed }
        model.previewTurnEnded(answer: ["A long answer."], question: nil)
        #expect(model.machine.phase == .speaking)
        model.retry()
        #expect(speech.stops == 1)
        #expect(model.caption == nil)
        #expect(model.machine.phase == .sending)
        gates.open(1, true)
        try await fixture.until { !composer.isSubmissionPending }
    }
}
