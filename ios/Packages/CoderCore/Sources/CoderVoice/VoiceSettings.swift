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

    /// How fast answers are read, as a multiple of the voice's own speed.
    public enum Speed: String, CaseIterable, Hashable, Sendable {
        case slower = "0.75"
        case normal = "1"
        case fast = "1.25"
        case faster = "1.5"
        case fastest = "2"

        /// `AVSpeechUtterance.rate` is not a multiple: 0.5 is the voice's own
        /// speed. The others are measured from the length of the speech, which
        /// was the same for every voice tried.
        var rate: Float {
            switch self {
            case .slower: 0.25
            case .normal: 0.5
            case .fast: 0.541
            case .faster: 0.585
            case .fastest: 0.673
            }
        }
    }

    public var sendAfterPause: SendAfterPause
    /// An `AVSpeechSynthesisVoice` identifier; nil is the language's default.
    public var voiceIdentifier: String?
    public var speed: Speed
    /// Speak one-line step summaries while the agent works.
    public var speaksSteps: Bool

    public init(sendAfterPause: SendAfterPause = .oneAndAHalfSeconds, voiceIdentifier: String? = nil, speed: Speed = .normal,
                speaksSteps: Bool = false) {
        self.sendAfterPause = sendAfterPause
        self.voiceIdentifier = voiceIdentifier
        self.speed = speed
        self.speaksSteps = speaksSteps
    }

    private enum Key {
        static let sendAfterPause = "voice.sendAfterPause"
        static let voiceIdentifier = "voice.voiceIdentifier"
        static let speed = "voice.speed"
        static let speaksSteps = "voice.speaksSteps"
    }

    public static func load(from defaults: UserDefaults = .standard) -> VoiceSettings {
        VoiceSettings(
            sendAfterPause: defaults.string(forKey: Key.sendAfterPause).flatMap(SendAfterPause.init) ?? .oneAndAHalfSeconds,
            voiceIdentifier: defaults.string(forKey: Key.voiceIdentifier),
            speed: defaults.string(forKey: Key.speed).flatMap(Speed.init) ?? .normal,
            speaksSteps: defaults.bool(forKey: Key.speaksSteps)
        )
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(sendAfterPause.rawValue, forKey: Key.sendAfterPause)
        defaults.set(voiceIdentifier, forKey: Key.voiceIdentifier)
        defaults.set(speed.rawValue, forKey: Key.speed)
        defaults.set(speaksSteps, forKey: Key.speaksSteps)
    }
}
