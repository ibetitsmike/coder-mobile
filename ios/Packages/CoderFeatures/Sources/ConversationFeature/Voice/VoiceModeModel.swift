import CoderVoice
import Foundation
import Observation
import os

/// Hands-free voice mode over one conversation:
/// `VoiceModeMachine` with the microphone, the synthesizer and the
/// composer's requests.
@MainActor
@Observable
public final class VoiceModeModel {
    public private(set) var machine: VoiceModeMachine
    public private(set) var level: Double = 0
    /// Set while the language's model downloads, the first time.
    public private(set) var downloadProgress: Double?
    /// What is being read aloud.
    public private(set) var caption: String?
    var isChatLoading: Bool { conversation.isReadingLastTurn }

    @ObservationIgnored public let composer: ComposerModel
    @ObservationIgnored private let conversation: ConversationModel
    @ObservationIgnored private let engine: any DictationEngine
    @ObservationIgnored private let speech: any SpeechOutput
    @ObservationIgnored private let context: ToolPresentationContext
    @ObservationIgnored private let audio: VoiceModeAudio
    @ObservationIgnored private let speechAllowance: @Sendable (_ characters: Int) -> Duration
    @ObservationIgnored private var recording: Task<Void, Never>?
    @ObservationIgnored private var recordingID = 0
    @ObservationIgnored private var speechID = 0
    @ObservationIgnored private var activeRuns = 0
    @ObservationIgnored private var hasCheckedForSecret = false
    @ObservationIgnored private var spokenToolIDs: Set<String> = []
    @ObservationIgnored private var turnRead: Task<Void, Never>?
    private static let log = Logger(subsystem: "com.coder.ios", category: "voice")

    public init(
        composer: ComposerModel,
        conversation: ConversationModel,
        engine: any DictationEngine,
        speech: any SpeechOutput,
        settings: VoiceSettings,
        context: ToolPresentationContext,
        audio: VoiceModeAudio,
        speechAllowance: @escaping @Sendable (_ characters: Int) -> Duration = { .seconds(5) + .milliseconds(120 * $0) }
    ) {
        self.speechAllowance = speechAllowance
        self.composer = composer
        self.conversation = conversation
        self.engine = engine
        self.speech = speech
        self.context = context
        self.audio = audio
        machine = VoiceModeMachine(
            pause: settings.sendAfterPause.duration,
            speaksSteps: settings.speaksSteps,
            isAgentBusy: composer.isBusy
        )
    }

    /// Runs voice mode for as long as the calling task lives: the audio
    /// session, the microphone, and a tick for the pause and the turn.
    public func run() async {
        activeRuns += 1
        do {
            try await audio.begin(engine.usesMicrophone)
        } catch {
            handle(.recordingFailed(.failed))
        }
        // A layout change runs two views at once for a moment, so only the
        // last run to leave tears down.
        defer {
            activeRuns -= 1
            if activeRuns == 0 { end() }
        }
        spokenToolIDs = Set(conversation.streamTools.map(\.id))
        if !composer.isBusy { await waitForNestedCalls() }
        guard !Task.isCancelled else { return }
        if !composer.isBusy, !hasCheckedForSecret {
            hasCheckedForSecret = true
            if let reading = conversation.transcript.map({ voiceTurnReading($0.parsedMessages) }), reading.asksForSecret {
                // It can open after the turn that asked.
                handle(.turnEnded(answer: reading.secretLines, question: nil, asksForSecret: true))
            }
        }
        if !machine.isMuted { startListening() }
        await withDiscardingTaskGroup { group in
            group.addTask { await self.followAgent() }
            group.addTask { await self.keepTime() }
        }
    }

    private func followAgent() async {
        let speaksSteps = machine.speaksSteps
        let activity = Observations { [composer, conversation] in
            let busy = composer.isBusy
            return (busy, busy && speaksSteps ? conversation.streamTools : [])
        }
        for await (busy, tools) in activity {
            observeAgent(busy: busy, tools: tools)
        }
    }

    private func waitForNestedCalls() async {
        // A question inside a bash call arrives after its message.
        for _ in 0..<50 where conversation.isReadingLastTurn { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// Wakes the machine only when a pause or a send can time out.
    private func keepTime() async {
        var wake: Task<Void, Never>?
        defer { wake?.cancel() }
        for await deadline in Observations({ self.machine.nextTick(after: .now) }) {
            wake?.cancel()
            guard let deadline else { continue }
            wake = Task {
                try? await Task.sleep(until: deadline)
                guard !Task.isCancelled else { return }
                handle(.tick(at: .now))
            }
        }
    }

    // MARK: Controls

    public func sendNow() { handle(.sendTapped) }
    public func stopSpeaking() { handle(.stopSpeakingTapped) }
    public func toggleMute() { handle(.muteToggled) }
    public func retry() { handle(.retryTapped) }
    public func chooseOption(_ index: Int) { handle(.optionTapped(index)) }

    /// The app lock ends voice mode at once. What was heard and not sent becomes text in the composer.
    public func closeForLock() {
        let heard = machine.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        handle(.closed)
        end()
        if !heard.isEmpty { composer.text = appendingDictation(heard, to: composer.text) }
        composer.isVoiceModePresented = false
    }

    /// The composer's Stop. No spoken command interrupts the agent.
    public func interrupt() async {
        await composer.interrupt()
    }

    #if DEBUG
    /// The design harness's fixed states: what a turn's end reads, and what
    /// was heard, sent at once.
    public func previewTurnEnded(answer: [String], question: QuestionForm?) {
        handle(.turnEnded(answer: answer, question: question))
    }

    public func previewHeard(_ text: String) {
        handle(.heard(text, at: .now))
        handle(.sendTapped)
    }
    #endif

    // MARK: Loop

    private func handle(_ event: VoiceModeMachine.Event) {
        var next = machine
        let effects = next.handle(event)
        // Most ticks change nothing; an equal write would still redraw
        // voice mode ten times a second.
        if next != machine { machine = next }
        for effect in effects {
            perform(effect)
        }
    }

    private func perform(_ effect: VoiceModeMachine.Effect) {
        switch effect {
        case .send(let text, let tag):
            if isChatLoading {
                handle(.sendFailed(tag))
            } else if let reading = conversation.transcript.map({ voiceTurnReading($0.parsedMessages) }), reading.asksForSecret {
                handle(.secretRefused(tag, reading.secretLines))
            } else {
                submit(tag) { try await $0.sendSpoken(text) }
            }
        case .submitAnswer(let message, let tag):
            submit(tag) { try await $0.submitAnswer(message) }
        case .restartListening:
            startListening()
        case .stopListening:
            stopListening()
        case .speak(let utterances):
            speechID += 1
            let id = speechID
            caption = utterances.joined(separator: " ")
            Task {
                let finished = await speakWithin(utterances)
                guard id == speechID else { return }
                if !finished { Self.log.error("Speech did not finish in time; listening again") }
                caption = nil
                handle(.speechFinished)
            }
        case .stopSpeaking:
            speechID += 1
            caption = nil
            speech.stop()
        case .playEarcon:
            audio.earcon()
        }
    }

    private func submit(_ tag: VoiceModeMachine.SendTag, _ request: @escaping @MainActor (ComposerModel) async throws -> Void) {
        guard composer.canSubmitChatTurn else {
            handle(.sendFailed(tag))
            return
        }
        let composer = composer
        Task {
            do {
                try await request(composer)
                handle(.sent(tag))
            } catch {
                handle(.sendFailed(tag))
            }
        }
    }

    /// The earcon when the agent starts, the answer when it stops, and
    /// step lines while it works.
    private func observeAgent(busy: Bool, tools: [MergedTool]) {
        if busy != machine.isAgentBusy {
            handle(.agentBusyChanged(busy))
            turnRead?.cancel()
            if !busy {
                // The final message lands as the stream settles.
                turnRead = Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    await waitForNestedCalls()
                    guard !Task.isCancelled, !machine.isAgentBusy else { return }
                    readTurn()
                }
            }
        }
        guard busy, machine.speaksSteps else { return }
        // A `bash` call is named by its description, its last argument.
        let tools = tools.filter { !$0.hasPartialArgs }
        let started = tools.filter { $0.status == .running && !spokenToolIDs.contains($0.id) }
        spokenToolIDs.formUnion(tools.map(\.id))
        if let latest = started.last, let line = voiceStepLine(latest, context: context) {
            handle(.step(line))
        }
    }

    private func readTurn() {
        guard let transcript = conversation.transcript else { return }
        var reading = voiceTurnReading(transcript.parsedMessages)
        if transcript.liveStatus.isFailed {
            reading.utterances.append(L10n.string("voice.turn.failed"))
        }
        let question = reading.question.flatMap { composer.queuedAnswer(to: $0) == nil ? $0 : nil }
        handle(.turnEnded(answer: reading.utterances, question: question, asksForSecret: reading.asksForSecret))
    }

    /// False when the synthesizer has not finished well after the text's
    /// length allows, so a stuck audio device cannot hold voice mode in
    /// Speaking.
    private func speakWithin(_ utterances: [String]) async -> Bool {
        let budget = speechAllowance(utterances.reduce(0) { $0 + $1.count })
        let speech = speech
        // Stopping ends `speak`, which ignores cancellation.
        let watchdog = Task {
            try? await Task.sleep(for: budget)
            guard !Task.isCancelled else { return false }
            speech.stop()
            return true
        }
        await speech.speak(utterances)
        watchdog.cancel()
        return await !watchdog.value
    }

    // MARK: Microphone

    private func startListening() {
        stopListening()
        let id = recordingID
        let engine = engine
        recording = Task { [weak self] in
            do {
                for try await event in engine.record() {
                    guard let self, self.recordingID == id else { return }
                    switch event {
                    case .preparing(let fraction): downloadProgress = fraction
                    case .recording: downloadProgress = nil
                    case .transcript(let text): handle(.heard(text, at: .now))
                    case .level(let level): self.level = level
                    }
                }
                guard let self, self.recordingID == id else { return }
                level = 0
                handle(.recordingEnded)
            } catch {
                guard let self, self.recordingID == id else { return }
                level = 0
                handle(.recordingFailed(error as? DictationFailure ?? .failed))
            }
        }
    }

    private func stopListening() {
        recordingID += 1
        recording?.cancel()
        recording = nil
        level = 0
        downloadProgress = nil
    }

    private func end() {
        stopListening()
        turnRead?.cancel()
        speechID += 1
        caption = nil
        speech.stop()
        // The speech task bails on the bumped id, so nothing else leaves
        // Speaking before a later run.
        handle(.speechFinished)
        audio.end()
    }
}

/// Voice mode's audio session and earcon, which tests replace.
public struct VoiceModeAudio {
    /// Takes whether the engine records the microphone.
    public var begin: @MainActor (_ recordsMicrophone: Bool) async throws -> Void
    public var end: @MainActor () -> Void
    /// Must return at once; `Earcon` plays off the main actor.
    public var earcon: @MainActor () -> Void

    public init(begin: @escaping @MainActor (_ recordsMicrophone: Bool) async throws -> Void, end: @escaping @MainActor () -> Void, earcon: @escaping @MainActor () -> Void) {
        self.begin = begin
        self.end = end
        self.earcon = earcon
    }

    /// `VoiceAudioSession` and the two-note `Earcon`.
    @MainActor
    public static func system() -> VoiceModeAudio {
        let earcon = Earcon()
        return VoiceModeAudio(begin: { try await VoiceAudioSession.begin(recordsMicrophone: $0) }, end: { VoiceAudioSession.end() }, earcon: { earcon.play() })
    }
}
