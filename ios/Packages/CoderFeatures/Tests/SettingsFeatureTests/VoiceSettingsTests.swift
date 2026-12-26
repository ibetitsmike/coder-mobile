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

    @Test("Choosing a speed saves it and reads a sample, which leaving the screen stops")
    func speedPlaysASample() async throws {
        final class Speech: SpeechOutput {
            var spoken: [String] = []
            var stops = 0
            func speak(_ utterances: [String]) async { spoken += utterances }
            func stop() { stops += 1 }
        }
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        var made: [(settings: VoiceSettings, speech: Speech)] = []
        let model = VoiceSettingsModel(defaults: defaults, makeSpeech: {
            made.append(($0, Speech()))
            return made[made.count - 1].speech
        })
        model.choose(.faster)
        model.choose(.fastest)
        while made.last?.speech.spoken.isEmpty == true { await Task.yield() }
        #expect(made.map(\.settings.speed) == [.faster, .fastest])
        #expect(made[0].speech.stops == 1)
        #expect(made[0].speech.spoken.isEmpty)
        #expect(made[1].speech.spoken == ["This is how answers sound."])
        #expect(VoiceSettings.load(from: defaults).speed == .fastest)
        model.stopSample()
        #expect(made[1].speech.stops == 1)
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