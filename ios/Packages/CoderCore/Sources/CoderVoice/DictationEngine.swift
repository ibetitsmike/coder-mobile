import Foundation

/// Why a recording ended early. The web shows "Mic access denied" for
/// `not-allowed` and "Voice input failed" otherwise
/// (`AgentChatInput.tsx:1408-1417`).
public enum DictationFailure: Error, Hashable, Sendable {
    case notAllowed
    case failed
}

public enum DictationEvent: Hashable, Sendable {
    /// The on-device model for the locale is downloading, the first time.
    case preparing(fractionCompleted: Double)
    /// Audio is flowing.
    case recording
    /// Everything heard so far: finalized text plus the current interim text.
    case transcript(String)
    /// The input level, 0 (silence) to 1.
    case level(Double)
}

/// On-device speech to text. Audio never leaves the device.
public protocol DictationEngine: Sendable {
    /// False hides the microphone, as the web hides it without the Speech API
    /// (`AgentChatInput.tsx:1385`).
    func isSupported() async -> Bool
    /// One recording. It ends when the consumer stops iterating, or by
    /// itself on an interruption or route change. It throws
    /// `DictationFailure`.
    func record() -> AsyncThrowingStream<DictationEvent, any Error>
    /// False when recordings hear something other than the microphone, as
    /// debug builds' `-CoderVoiceInput` does.
    var usesMicrophone: Bool { get }
}

extension DictationEngine {
    public var usesMicrophone: Bool { true }
}

extension Locale {
    /// The user's first preferred language, as the web uses
    /// `navigator.language` (`useSpeechRecognition.ts:104`). The app's own
    /// locale is English whatever the user speaks.
    public static var dictation: Locale {
        Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
    }
}
