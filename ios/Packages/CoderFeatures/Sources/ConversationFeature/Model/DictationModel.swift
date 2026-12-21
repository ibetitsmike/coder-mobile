import CoderVoice
import Foundation
import Observation

/// A composer's voice input (docs/07 section 3.10): the state of
/// `useSpeechRecognition.ts` over an on-device `DictationEngine`.
@MainActor
@Observable
public final class DictationModel {
    /// The microphone shows only when the engine handles the user's
    /// language (`AgentChatInput.tsx:1385`).
    public private(set) var isSupported = false
    public private(set) var isRecording = false
    /// Set while the language's model downloads, the first time.
    public private(set) var downloadProgress: Double?
    public private(set) var level: Double = 0
    public private(set) var error: DictationFailure?

    @ObservationIgnored private let engine: (any DictationEngine)?
    @ObservationIgnored private var recording: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    public init(engine: (any DictationEngine)?) {
        self.engine = engine
    }

    public func checkSupport() async {
        guard let engine else { return }
        isSupported = await engine.isSupported()
    }

    /// `onTranscript` gets everything heard so far, on every update.
    func start(onTranscript: @escaping @MainActor (String) -> Void) {
        guard let engine else { return }
        end()
        error = nil
        isRecording = true
        let id = generation
        recording = Task { [weak self] in
            do {
                for try await event in engine.record() {
                    guard let self, self.generation == id else { return }
                    switch event {
                    case .preparing(let fraction): downloadProgress = fraction
                    case .recording: downloadProgress = nil
                    case .transcript(let text): onTranscript(text)
                    case .level(let level): self.level = level
                    }
                }
                self?.finish(id, error: nil)
            } catch {
                self?.finish(id, error: error as? DictationFailure ?? .failed)
            }
        }
    }

    /// Accept keeps what was heard. Results still on their way are dropped,
    /// as the web applies none once recording ends (`AgentChatInput.tsx:466-472`).
    func stop() {
        end()
    }

    func cancel() {
        end()
        error = nil
    }

    private func end() {
        generation += 1
        recording?.cancel()
        recording = nil
        reset()
    }

    private func finish(_ id: Int, error: DictationFailure?) {
        guard id == generation else { return }
        recording = nil
        reset()
        self.error = error
    }

    private func reset() {
        isRecording = false
        downloadProgress = nil
        level = 0
    }
}
