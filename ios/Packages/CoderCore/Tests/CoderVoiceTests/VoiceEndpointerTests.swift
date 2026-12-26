import Foundation
import Testing
@testable import CoderVoice

struct VoiceEndpointerTests {
    let start = ContinuousClock.now

    @Test func aPauseAfterSpeechIsDue() {
        var endpointer = VoiceEndpointer(pause: .milliseconds(1500))
        endpointer.heard("Run the", at: start)
        endpointer.heard("Run the tests", at: start + .milliseconds(400))
        #expect(!endpointer.isDue(at: start + .milliseconds(1800)))
        #expect(endpointer.isDue(at: start + .milliseconds(1900)))
    }

    @Test func anUnchangedTranscriptDoesNotMoveTheDeadline() {
        var endpointer = VoiceEndpointer(pause: .seconds(1))
        endpointer.heard("Run", at: start)
        endpointer.heard("Run ", at: start + .milliseconds(900))
        #expect(endpointer.isDue(at: start + .seconds(1)))
    }

    @Test func silenceAloneIsNeverDue() {
        var endpointer = VoiceEndpointer(pause: .seconds(1))
        endpointer.heard("  ", at: start)
        #expect(!endpointer.isDue(at: start + .seconds(5)))
    }

    @Test func tapToSendIsNeverDue() {
        var endpointer = VoiceEndpointer(pause: VoiceSettings.SendAfterPause.tapToSend.duration)
        endpointer.heard("Run the tests", at: start)
        #expect(!endpointer.isDue(at: start + .seconds(60)))
    }

    @Test func resetForgetsTheUtterance() {
        var endpointer = VoiceEndpointer(pause: .seconds(1))
        endpointer.heard("Run", at: start)
        endpointer.reset()
        #expect(!endpointer.isDue(at: start + .seconds(2)))
        #expect(endpointer.text.isEmpty)
    }
}

struct VoiceSettingsTests {
    @Test func roundTripsThroughDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "VoiceSettingsTests"))
        defaults.removePersistentDomain(forName: "VoiceSettingsTests")
        #expect(VoiceSettings.load(from: defaults) == VoiceSettings())
        let settings = VoiceSettings(sendAfterPause: .tapToSend, voiceIdentifier: "voice", speed: .faster, speaksSteps: true)
        settings.save(to: defaults)
        #expect(VoiceSettings.load(from: defaults) == settings)
    }
}
