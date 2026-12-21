#if DEBUG
import CoderVoice
import ConversationFeature
import Foundation

/// The harness's dictation: the microphone always shows, and a recording
/// hears `-CoderVoiceInput`, or silence without it, unless a screen scripts
/// it. It never reaches the mic, so a fresh simulator shows no permission
/// alert.
struct HarnessDictationEngine: DictationEngine {
    enum Script: Sendable {
        case voiceInput
        /// Hears `text` as interim text, then keeps listening.
        case phrase(String)
        case denied
    }

    var script: Script = .voiceInput

    func isSupported() async -> Bool { true }

    var usesMicrophone: Bool { false }

    func record() -> AsyncThrowingStream<DictationEvent, any Error> {
        switch script {
        case .voiceInput:
            guard ProcessInfo.processInfo.arguments.contains("-CoderVoiceInput") else {
                return Self(script: .phrase("")).record()
            }
            return Voice.dictationEngine.record()
        case .denied:
            return AsyncThrowingStream { $0.finish(throwing: DictationFailure.notAllowed) }
        case .phrase(let text):
            return AsyncThrowingStream { events in
                let task = Task {
                    events.yield(.recording)
                    events.yield(.transcript(text))
                    let levels = [0.35, 0.7, 0.5, 0.9, 0.6, 0.3, 0.8]
                    var index = 0
                    while !Task.isCancelled {
                        events.yield(.level(levels[index % levels.count]))
                        index += 1
                        try? await Task.sleep(for: .milliseconds(120))
                    }
                }
                events.onTermination = { _ in task.cancel() }
            }
        }
    }

    /// The conversation's composer with a recording started.
    @MainActor
    static func recording(_ script: Script, in conversation: ConversationModel, modelName: String = "Sonnet 5.5") -> ComposerModel {
        let composer = ConversationHarness.composer(for: conversation, modelName: modelName, dictation: HarnessDictationEngine(script: script))
        composer.startDictation()
        return composer
    }

    /// A model name long enough to crowd the composer's bottom row, as a
    /// local model's often is.
    static let longModelName = "GLM-5.3 Flash (local, 256K context window)"
}

/// Voice mode in a fixed state for the design harness: no audio session,
/// and speech that never finishes, so "Speaking" stays on screen.
enum VoiceModeHarness {
    enum State {
        case listening, working, speaking, question
        /// A send that failed, then a denied mic: both notices, with Retry.
        case failures
    }

    @MainActor
    final class SilentSpeech: SpeechOutput {
        func speak(_ utterances: [String]) async {
            try? await Task.sleep(for: .seconds(3600))
        }

        func stop() {}
    }

    static let answer = [
        "Replaced the sleep with a trap on the heartbeat ticker, so the test waits for the flush.",
        "Ran 3 steps, changed 1 file.",
    ]

    static let question = QuestionForm(
        toolID: "toolu_harness_question",
        questions: [QuestionPrompt(header: "Fix", question: "Which fix should I keep?", options: [
            QuestionOption(label: "Wait for the heartbeat flush", description: ""),
            QuestionOption(label: "Retry the status check", description: ""),
            QuestionOption(label: "Keep both", description: ""),
        ])],
        status: .completed,
        isLatest: true,
        previousResponseText: nil
    )

    @MainActor
    static func conversation(_ state: State) -> ConversationModel {
        ConversationHarness.model(idle: state != .working)
    }

    @MainActor
    static func composer(_ state: State, _ conversation: ConversationModel) -> ComposerModel {
        if state == .failures {
            return ConversationHarness.composer(
                for: conversation,
                dictation: HarnessDictationEngine(script: .denied),
                sendMessage: { _ in throw URLError(.notConnectedToInternet) }
            )
        }
        let script: HarnessDictationEngine.Script = state == .listening ? .phrase("Now add a changelog entry for the fix") : .phrase("")
        return ConversationHarness.composer(for: conversation, dictation: HarnessDictationEngine(script: script))
    }

    @MainActor
    static func voiceMode(_ state: State, _ conversation: ConversationModel, _ composer: ComposerModel) -> VoiceModeModel {
        let model = VoiceModeModel(
            composer: composer,
            conversation: conversation,
            engine: composer.voiceModeEngine ?? HarnessDictationEngine(),
            speech: SilentSpeech(),
            settings: VoiceSettings(sendAfterPause: .tapToSend),
            context: ConversationHarness.context,
            audio: VoiceModeAudio(begin: { _ in }, end: {}, earcon: {}),
            speechAllowance: { _ in .seconds(3600) }
        )
        composer.isVoiceModePresented = true
        switch state {
        case .listening, .working:
            break
        case .speaking:
            model.previewTurnEnded(answer: answer, question: nil)
        case .question:
            model.previewTurnEnded(answer: [], question: question)
            model.previewHeard("the first one")
        case .failures:
            model.previewHeard("Now add a changelog entry for the fix")
        }
        return model
    }

    @MainActor
    static func screen(_ state: State) -> HarnessConversation {
        HarnessConversation(
            model: conversation(state),
            composer: { composer(state, $0) },
            voiceMode: { voiceMode(state, $0, $1) }
        )
    }
}
#endif
