import CoderVoice
import Foundation

enum Voice {
    /// The composers' engine.
    static let dictationEngine = engines.dictation
    /// Voice mode's engine, with echo cancellation.
    static let conversationEngine = engines.conversation

    private static let engines = makeEngines()

    /// Debug builds take `-CoderVoiceInput <path>[,<path>...]` in place of
    /// the mic. Each recording
    /// hears the next audio file through the speech engine, or the next line
    /// of a `.txt` file typed out as speech would be, for the simulator,
    /// which has no on-device speech model.
    private static func makeEngines() -> (dictation: any DictationEngine, conversation: any DictationEngine) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-CoderVoiceInput"), index + 1 < arguments.count {
            let urls = arguments[index + 1].split(separator: ",").map { URL(fileURLWithPath: String($0)) }
            if let script = urls.first, script.pathExtension == "txt" {
                let lines = ((try? String(contentsOf: script, encoding: .utf8)) ?? "")
                    .split(separator: "\n").map(String.init)
                let engine = ScriptedDictationEngine(scripts: PromptQueue(lines))
                return (engine, engine)
            }
            let engine = SpeechDictationEngine(source: .files(PromptQueue(urls)))
            return (engine, engine.with(profile: .conversation))
        }
        #endif
        let engine = SpeechDictationEngine()
        return (engine, engine.with(profile: .conversation))
    }
}
