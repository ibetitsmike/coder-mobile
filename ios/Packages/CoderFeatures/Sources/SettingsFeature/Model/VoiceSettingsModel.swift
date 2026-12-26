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
    @ObservationIgnored private let makeSpeech: @MainActor (VoiceSettings) -> any SpeechOutput
    @ObservationIgnored private var sample: (speech: any SpeechOutput, task: Task<Void, Never>)?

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
        requestPersonalVoice: @escaping @MainActor () async -> Bool = { await SpeechVoiceOption.requestPersonalVoice() },
        makeSpeech: @escaping @MainActor (VoiceSettings) -> any SpeechOutput = { SystemSpeechOutput(settings: $0, usesAppAudio: false) }
    ) {
        self.defaults = defaults
        self.voicesProvider = voices
        self.personalVoiceRequester = requestPersonalVoice
        self.makeSpeech = makeSpeech
        settings = VoiceSettings.load(from: defaults)
    }

    public var hasPersonalVoice: Bool {
        voices.contains { $0.isPersonal }
    }

    /// Saves the speed and reads a sample with it.
    public func choose(_ speed: VoiceSettings.Speed) {
        settings.speed = speed
        stopSample()
        let speech = makeSpeech(settings)
        sample = (speech, Task {
            // Stopping a sample that has not started must keep it from starting.
            guard !Task.isCancelled else { return }
            await speech.speak([L10n.string("voice.speed.sample")])
        })
    }

    public func stopSample() {
        sample?.task.cancel()
        sample?.speech.stop()
        sample = nil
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
