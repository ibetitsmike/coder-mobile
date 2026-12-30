import CoderVoice
import Foundation

/// Voice mode's loop without the audio: it hears
/// transcripts, sends after a pause, reads the answer aloud, and answers a
/// question card by voice. Each event returns the effects the model runs.
public struct VoiceModeMachine: Hashable, Sendable {
    public typealias Instant = ContinuousClock.Instant

    public enum Phase: Hashable, Sendable {
        case listening
        /// A message is on its way.
        case sending
        /// The synthesizer is reading aloud.
        case speaking
    }

    /// One request: the message it carries and which attempt sent it. A
    /// result of an earlier request must not settle a newer one.
    public struct SendTag: Hashable, Sendable {
        public let message: Int
        public let attempt: Int
    }

    /// An `ask_user_question` card answered by voice: each question is read
    /// with its options numbered, and an option heard is repeated back until
    /// a "yes" or a tap.
    public struct QuestionFlow: Hashable, Sendable {
        public var toolID: String
        public var questions: [QuestionPrompt]
        public var answers: [QuestionAnswer] = []
        public var proposed: Int?
        public var isAsync = false

        public var current: QuestionPrompt? {
            answers.count < questions.count ? questions[answers.count] : nil
        }
    }

    public enum Event: Hashable, Sendable {
        case heard(String, at: Instant)
        case tick(at: Instant)
        case sendTapped
        case sent(SendTag)
        case sendFailed(SendTag)
        /// The last turn asks for a secret, so the message was not sent. It can be the secret, so there is no Retry.
        case secretRefused(SendTag, [String])
        case agentBusyChanged(Bool)
        /// The turn ended: the answer to read and the card it asks, if any.
        case turnEnded(answer: [String], question: QuestionForm?, asksForSecret: Bool = false)
        /// A one-line step summary while the agent works.
        case step(String)
        case speechFinished
        case stopSpeakingTapped
        case muteToggled
        case closed
        /// The recording stopped by itself, as on a call or a route change.
        case recordingEnded
        case recordingFailed(DictationFailure)
        case optionTapped(Int)
        case retryTapped
    }

    public enum Effect: Hashable, Sendable {
        /// The composer's send, queued while a turn runs.
        case send(String, SendTag)
        /// The question card's answer message.
        case submitAnswer(String, SendTag)
        /// Ends the recording and starts a fresh one, so the next transcript
        /// starts empty.
        case restartListening
        case stopListening
        case speak([String])
        case stopSpeaking
        case playEarcon
    }

    public private(set) var phase: Phase = .listening
    /// What the user is saying now.
    public private(set) var transcript = ""
    public private(set) var isMuted = false
    public private(set) var isAgentBusy: Bool
    public private(set) var question: QuestionFlow?
    private(set) var asksForSecret = false
    /// The last send failed and has not gone through since.
    public private(set) var sendFailed = false
    /// Why the mic stopped, until Unmute. Kept apart from `sendFailed` so a
    /// mic failure never takes away the Retry.
    public private(set) var micFailure: DictationFailure?
    public var speaksSteps: Bool
    private var endpointer: VoiceEndpointer
    /// What the last commit sent, kept for Retry until it goes through.
    private var lastSend: Outgoing?
    /// The newest request's attempt number; only its result moves the phase.
    private var attempts = 0
    /// Attempts whose result has not come back.
    private var inFlight: Set<Int> = []
    /// The first tick seen while sending.
    private var sendingSince: Instant?
    /// A send that has not answered by then counts as failed, so voice mode
    /// never stays in Sending.
    static let sendTimeout: Duration = .seconds(30)

    public init(pause: Duration?, speaksSteps: Bool = false, isAgentBusy: Bool = false) {
        endpointer = VoiceEndpointer(pause: pause)
        self.speaksSteps = speaksSteps
        self.isAgentBusy = isAgentBusy
    }

    /// Send waits for a tap instead of a pause.
    public var waitsForTap: Bool { endpointer.pause == nil }

    public var canSend: Bool {
        phase != .sending && !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Retry sends the failed message again; the button shows only then.
    /// While a timed-out request is still out, the composer would refuse the
    /// retry, and once it settles a retry would send it twice.
    public var canRetry: Bool {
        sendFailed && phase != .sending && lastSend != nil && inFlight.isEmpty
    }

    /// The first instant a `.tick` can change anything, or nil while none
    /// can: the end of the pause while listening, and the send timeout
    /// while sending (`now` until a tick has timed the send).
    public func nextTick(after now: Instant) -> Instant? {
        switch phase {
        case .sending: sendingSince.map { $0 + Self.sendTimeout } ?? now
        case .listening: endpointer.deadline
        case .speaking: nil
        }
    }

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .heard(let text, let now):
            guard !isMuted else { return [] }
            var effects: [Effect] = []
            if phase == .speaking, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Barge-in: speaking over the answer stops it.
                phase = .listening
                effects.append(.stopSpeaking)
            }
            transcript = text
            endpointer.heard(text, at: now)
            return effects

        case .tick(let now):
            if phase == .sending {
                guard let sendingSince else {
                    sendingSince = now
                    return []
                }
                guard sendingSince.duration(to: now) >= Self.sendTimeout else { return [] }
                phase = .listening
                sendFailed = true
                return []
            }
            guard phase == .listening, endpointer.isDue(at: now) else { return [] }
            return commit()

        case .sendTapped:
            guard canSend else { return [] }
            let stop: [Effect] = phase == .speaking ? [.stopSpeaking] : []
            phase = .listening
            return stop + commit()

        case .sent(let tag):
            inFlight.remove(tag.attempt)
            let isLatest = tag.attempt == attempts
            if phase == .sending, isLatest { phase = .listening }
            // A send that answers after its timeout went through after all,
            // unless a newer commit replaced it or a Retry of it is on its way.
            if tag.message == lastSend?.message, isLatest || phase != .sending {
                sendFailed = false
                lastSend = nil
            }
            return []

        case .sendFailed(let tag):
            inFlight.remove(tag.attempt)
            guard tag.attempt == attempts, tag.message == lastSend?.message else { return [] }
            if phase == .sending { phase = .listening }
            sendFailed = true
            return []

        case .secretRefused(let tag, let lines):
            inFlight.remove(tag.attempt)
            lastSend = nil
            sendFailed = false
            return speak(lines)

        case .retryTapped:
            guard canRetry else { return [] }
            let stop: [Effect] = phase == .speaking ? [.stopSpeaking] : []
            return stop + attempt()

        case .agentBusyChanged(let busy):
            if busy { asksForSecret = false }
            guard busy != isAgentBusy else { return [] }
            isAgentBusy = busy
            guard busy else { return [] }
            // The card was answered, by voice or by a tap.
            question = nil
            return [.playEarcon]

        case .turnEnded(let answer, let form, let asksForSecret):
            self.asksForSecret = asksForSecret
            var utterances = answer
            if let form, form.isOpen, form.previousResponseText == nil, !form.questions.isEmpty {
                let flow = QuestionFlow(toolID: form.toolID, questions: form.questions, isAsync: form.isAsync)
                question = flow
                utterances += Self.read(flow)
            }
            return speak(utterances)

        case .step(let line):
            guard speaksSteps, phase == .listening, transcript.isEmpty else { return [] }
            return speak([line])

        case .speechFinished:
            if phase == .speaking { phase = .listening }
            return []

        case .stopSpeakingTapped:
            guard phase == .speaking else { return [] }
            phase = .listening
            return [.stopSpeaking]

        case .muteToggled:
            isMuted.toggle()
            if isMuted {
                transcript = ""
                endpointer.reset()
                return [.stopListening]
            }
            micFailure = nil
            return [.restartListening]

        case .closed:
            isMuted = true
            transcript = ""
            endpointer.reset()
            return [.stopListening]

        case .recordingEnded:
            // What was heard still sends after the pause.
            isMuted = true
            return []

        case .recordingFailed(let failure):
            // A second run's failed audio session start lands here while the
            // first run still records.
            isMuted = true
            micFailure = failure
            return [.stopListening]

        case .optionTapped(let index):
            guard let options = question?.current?.options, options.indices.contains(index) else { return [] }
            let stop: [Effect] = phase == .speaking ? [.stopSpeaking] : []
            if phase == .speaking { phase = .listening }
            return stop + choose(index)
        }
    }

    /// Sends what was heard, or answers the question with it.
    private mutating func commit() -> [Effect] {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        transcript = ""
        endpointer.reset()
        // A recording that ended by itself muted voice mode; what it heard
        // still sends, but the mic stays off.
        let restart: [Effect] = isMuted ? [] : [.restartListening]
        if asksForSecret {
            // What is said now can be the secret, and must not become a chat message.
            return restart + speak([L10n.string("voice.question.secret")])
        }
        if question != nil { return restart + answer(text) }
        return restart + send(text, isAnswer: false)
    }

    private struct Outgoing: Hashable, Sendable {
        var text: String
        var isAnswer: Bool
        var message: Int
    }

    private mutating func send(_ text: String, isAnswer: Bool) -> [Effect] {
        lastSend = Outgoing(text: text, isAnswer: isAnswer, message: attempts + 1)
        return attempt()
    }

    /// A new request for `lastSend`, under a tag no earlier request has.
    private mutating func attempt() -> [Effect] {
        guard let lastSend else { return [] }
        attempts += 1
        inFlight.insert(attempts)
        phase = .sending
        sendingSince = nil
        sendFailed = false
        let tag = SendTag(message: lastSend.message, attempt: attempts)
        return [lastSend.isAnswer ? .submitAnswer(lastSend.text, tag) : .send(lastSend.text, tag)]
    }

    private mutating func speak(_ utterances: [String]) -> [Effect] {
        guard !utterances.isEmpty else { return [] }
        phase = .speaking
        return [.speak(utterances)]
    }

    private mutating func answer(_ text: String) -> [Effect] {
        guard var flow = question, let current = flow.current else { return [] }
        let labels = current.options.map(\.label)
        let heard = matchSpokenOption(text, labels: labels)
        if let proposed = flow.proposed {
            if isSpokenYes(text), heard == nil || heard == proposed { return choose(proposed) }
            if isSpokenNo(text), heard == nil {
                flow.proposed = nil
                question = flow
                return speak([L10n.string("voice.question.again")])
            }
        }
        guard let heard else {
            return speak([L10n.string("voice.question.noMatch")])
        }
        flow.proposed = heard
        question = flow
        return speak([L10n.format("voice.question.confirm", optionLabel(current, heard))])
    }

    private mutating func choose(_ index: Int) -> [Effect] {
        guard var flow = question, let current = flow.current else { return [] }
        flow.answers.append(.option(label: current.options[index].label, index: index))
        flow.proposed = nil
        guard flow.current == nil else {
            question = flow
            return speak(Self.read(flow))
        }
        question = nil
        return send(answerMessage(formatAnswerMessage(flow.questions, flow.answers), toolID: flow.toolID, isAsync: flow.isAsync), isAnswer: true)
    }

    /// The current question with its options numbered.
    static func read(_ flow: QuestionFlow) -> [String] {
        guard let current = flow.current else { return [] }
        let options = current.options.indices.map { index in
            L10n.format("voice.question.option", index + 1, optionLabel(current, index))
        }
        return [current.question] + options + [L10n.string("voice.question.prompt")]
    }
}

private func optionLabel(_ question: QuestionPrompt, _ index: Int) -> String {
    let label = question.options[index].label
    return label.isEmpty ? L10n.format("voice.question.optionNumber", index + 1) : label
}
