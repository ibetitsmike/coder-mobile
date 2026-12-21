import CoderVoice
import Foundation
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Voice settings")
struct VoiceSettingsTests {
    @Test("Defaults are 1.5 seconds, no chosen voice and no spoken steps")
    func defaults() {
        let model = VoiceSettingsModel(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        #expect(model.settings.sendAfterPause == .oneAndAHalfSeconds)
        #expect(model.settings.voiceIdentifier == nil)
        #expect(model.settings.speaksSteps == false)
    }

    @Test("Changing the pause saves it to defaults")
    func savesPause() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = VoiceSettingsModel(defaults: defaults)
        model.settings.sendAfterPause = .twoAndAHalfSeconds
        #expect(defaults.string(forKey: "voice.sendAfterPause") == "2.5")
    }

    @Test("A refused Personal Voice request records the denial")
    func deniedPersonalVoice() async {
        let model = VoiceSettingsModel(
            defaults: UserDefaults(suiteName: UUID().uuidString)!,
            requestPersonalVoice: { false }
        )
        await model.requestPersonalVoice()
        #expect(model.isPersonalVoiceDenied)
    }

    @Test("An allowed Personal Voice request reloads the voices")
    func allowedPersonalVoice() async {
        let first: [SpeechVoiceOption] = [
            SpeechVoiceOption(id: "a", name: "Anna", isEnhanced: false, isPersonal: false),
        ]
        let second = first + [
            SpeechVoiceOption(id: "b", name: "Mine", isEnhanced: false, isPersonal: true),
        ]
        var call = 0
        let model = VoiceSettingsModel(
            defaults: UserDefaults(suiteName: UUID().uuidString)!,
            voices: {
                call += 1
                return call == 1 ? first : second
            },
            requestPersonalVoice: { true }
        )
        model.reloadVoices()
        #expect(!model.hasPersonalVoice)
        await model.requestPersonalVoice()
        #expect(model.hasPersonalVoice)
        #expect(model.voices == second)
    }
}