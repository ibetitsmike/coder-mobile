import Foundation

/// Voice mode's settings, kept on this device.
public struct VoiceSettings: Hashable, Sendable {
    /// "Send after pause": how long a pause sends what was said, or never
    /// (the user taps Send).
    public enum SendAfterPause: String, CaseIterable, Hashable, Sendable {
        case oneSecond = "1"
        case oneAndAHalfSeconds = "1.5"
        case twoAndAHalfSeconds = "2.5"
        case tapToSend = "tap"

        public var duration: Duration? {
            switch self {
            case .oneSecond: .seconds(1)
            case .oneAndAHalfSeconds: .milliseconds(1500)
            case .twoAndAHalfSeconds: .milliseconds(2500)
            case .tapToSend: nil
            }
        }
    }

    public var sendAfterPause: SendAfterPause
    /// An `AVSpeechSynthesisVoice` identifier; nil is the language's default.
    public var voiceIdentifier: String?
    /// Speak one-line step summaries while the agent works.
    public var speaksSteps: Bool

    public init(sendAfterPause: SendAfterPause = .oneAndAHalfSeconds, voiceIdentifier: String? = nil, speaksSteps: Bool = false) {
        self.sendAfterPause = sendAfterPause
        self.voiceIdentifier = voiceIdentifier
        self.speaksSteps = speaksSteps
    }

    private enum Key {
        static let sendAfterPause = "voice.sendAfterPause"
        static let voiceIdentifier = "voice.voiceIdentifier"
        static let speaksSteps = "voice.speaksSteps"
    }

    public static func load(from defaults: UserDefaults = .standard) -> VoiceSettings {
        VoiceSettings(
            sendAfterPause: defaults.string(forKey: Key.sendAfterPause).flatMap(SendAfterPause.init) ?? .oneAndAHalfSeconds,
            voiceIdentifier: defaults.string(forKey: Key.voiceIdentifier),
            speaksSteps: defaults.bool(forKey: Key.speaksSteps)
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(sendAfterPause.rawValue, forKey: Key.sendAfterPause)
        defaults.set(voiceIdentifier, forKey: Key.voiceIdentifier)
        defaults.set(speaksSteps, forKey: Key.speaksSteps)
    }
}
