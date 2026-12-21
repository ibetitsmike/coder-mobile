import CoderVoice
import Foundation
import Observation

/// Voice mode's settings and the speech voices it can use.
@MainActor
@Observable
public final class VoiceSettingsModel {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let voicesProvider: @MainActor () -> [SpeechVoiceOption]
    @ObservationIgnored private let personalVoiceRequester: @MainActor () async -> Bool

    /// Saved to defaults on every change.
    public var settings: VoiceSettings {
        didSet { settings.save(to: defaults) }
    }
    /// Loaded when the screen shows, as listing voices takes a moment.
    public private(set) var voices: [SpeechVoiceOption] = []
    /// Set when the user refused the Personal Voice permission.
    public private(set) var isPersonalVoiceDenied = false

    public init(
        defaults: UserDefaults = .standard,
        voices: @escaping @MainActor () -> [SpeechVoiceOption] = { SpeechVoiceOption.available() },
        requestPersonalVoice: @escaping @MainActor () async -> Bool = { await SpeechVoiceOption.requestPersonalVoice() }
    ) {
        self.defaults = defaults
        self.voicesProvider = voices
        self.personalVoiceRequester = requestPersonalVoice
        settings = VoiceSettings.load(from: defaults)
    }

    public var hasPersonalVoice: Bool {
        voices.contains { $0.isPersonal }
    }

    public func reloadVoices() {
        voices = voicesProvider()
    }

    public func requestPersonalVoice() async {
        if await personalVoiceRequester() {
            reloadVoices()
        } else {
            isPersonalVoiceDenied = true
        }
    }
}
