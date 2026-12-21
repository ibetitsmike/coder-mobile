import Foundation
import Testing
@testable import CoderVoice

/// Runs the real engine on a recorded prompt. The simulator has no on-device
/// speech model, so this runs on the Mac:
/// `say -o p.aiff "Run the tests"; CODER_VOICE_FILE=p.aiff swift test --filter SpeechDictationEngineTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CODER_VOICE_FILE"] != nil))
struct SpeechDictationEngineTests {
    @Test func transcribesARecordedPrompt() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["CODER_VOICE_FILE"])
        let engine = SpeechDictationEngine(source: .files(PromptQueue([URL(fileURLWithPath: path)])), locale: Locale(identifier: "en-US"))
        #expect(await engine.isSupported())
        let heard = Task {
            var transcript = ""
            for try await event in engine.record() {
                if case .transcript(let text) = event { transcript = text }
            }
            return transcript
        }
        let seconds = Double(ProcessInfo.processInfo.environment["CODER_VOICE_SECONDS"] ?? "") ?? 8
        try await Task.sleep(for: .seconds(seconds))
        heard.cancel()
        let transcript = try await heard.value
        print("Heard: \(transcript)")
        #expect(!transcript.isEmpty)
    }
}
