import AVFoundation
import Foundation

/// Reads text aloud for voice mode.
@MainActor
public protocol SpeechOutput: AnyObject {
    /// Speaks the utterances in order and returns when they are done or
    /// stopped.
    func speak(_ utterances: [String]) async
    func stop()
}

/// `AVSpeechSynthesizer` with the voice and speed chosen in Settings. Debug
/// builds log each utterance as it starts, under `com.coder.ios` `voice`.
/// Release builds do not: the text is chat content.
@MainActor
public final class SystemSpeechOutput: NSObject, SpeechOutput {
    private let synthesizer = AVSpeechSynthesizer()
    private let voice: AVSpeechSynthesisVoice?
    private let rate: Float
    private var unfinished: Set<ObjectIdentifier> = []
    private var finished: CheckedContinuation<Void, Never>?

    /// `usesAppAudio` is off for a sample outside voice mode: the system then
    /// lowers other audio while it plays, and the app has no session to set up.
    public init(settings: VoiceSettings, usesAppAudio: Bool = true, locale: Locale = .dictation) {
        rate = settings.speed.rate
        voice = settings.voiceIdentifier.flatMap(AVSpeechSynthesisVoice.init(identifier:))
            ?? AVSpeechSynthesisVoice(language: locale.identifier(.bcp47))
        super.init()
        synthesizer.delegate = self
        #if os(iOS)
        synthesizer.usesApplicationAudioSession = usesAppAudio
        #endif
    }

    public func speak(_ utterances: [String]) async {
        stop()
        guard !utterances.isEmpty else { return }
        await withCheckedContinuation { continuation in
            finished = continuation
            for text in utterances {
                let utterance = AVSpeechUtterance(string: text)
                utterance.voice = voice
                utterance.rate = rate
                unfinished.insert(ObjectIdentifier(utterance))
                synthesizer.speak(utterance)
            }
        }
    }

    public func stop() {
        if synthesizer.isSpeaking || synthesizer.isPaused { synthesizer.stopSpeaking(at: .immediate) }
        unfinished = []
        finished?.resume()
        finished = nil
    }

    private func ended(_ id: ObjectIdentifier) {
        guard unfinished.remove(id) != nil, unfinished.isEmpty else { return }
        finished?.resume()
        finished = nil
    }
}

extension SystemSpeechOutput: AVSpeechSynthesizerDelegate {
    #if DEBUG
    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        voiceLog.info("Speaking: \(utterance.speechString, privacy: .public)")
    }
    #endif

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.ended(id) }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.ended(id) }
    }
}

/// A voice the user can pick in Settings.
public struct SpeechVoiceOption: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var isEnhanced: Bool
    public var isPersonal: Bool

    public init(id: String, name: String, isEnhanced: Bool, isPersonal: Bool) {
        self.id = id
        self.name = name
        self.isEnhanced = isEnhanced
        self.isPersonal = isPersonal
    }

    /// System voices for the language, best quality first, and Personal
    /// Voices once the user allows them.
    public static func available(for locale: Locale = .dictation) -> [SpeechVoiceOption] {
        let language = locale.language.languageCode?.identifier
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.voiceTraits.contains(.isPersonalVoice) || Locale(identifier: $0.language).language.languageCode?.identifier == language }
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { $0.quality.rawValue != $1.quality.rawValue ? $0.quality.rawValue > $1.quality.rawValue : $0.name < $1.name }
            .map { voice in
                SpeechVoiceOption(
                    id: voice.identifier,
                    name: voice.name,
                    isEnhanced: voice.quality != .default,
                    isPersonal: voice.voiceTraits.contains(.isPersonalVoice)
                )
            }
    }

    /// Asks once for Personal Voice; true when allowed.
    public static func requestPersonalVoice() async -> Bool {
        await AVSpeechSynthesizer.requestPersonalVoiceAuthorization() == .authorized
    }
}
