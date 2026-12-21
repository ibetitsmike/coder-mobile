import CoderVoice
import Foundation
import SwiftUI
import Testing
@testable import ConversationFeature

private func scripted(_ script: String) -> ScriptedDictationEngine {
    ScriptedDictationEngine(script: script, wordInterval: .milliseconds(1))
}

@MainActor
@Suite struct ComposerDictationTests {
    @Test func aTranscriptAppendsToTheDraftWhileRecording() async throws {
        let fixture = try ComposerFixture(dictation: scripted("the tests"))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "Fix"
        fixture.composer.startDictation()
        try await fixture.until { fixture.composer.text == "Fix the tests" }
        #expect(fixture.composer.text == "Fix the tests")
        #expect(fixture.composer.dictation.isRecording)
    }

    @Test func aTranscriptReachesTheKeyboard() async throws {
        let fixture = try ComposerFixture(dictation: scripted("the tests"))
        try await fixture.start()
        defer { fixture.stop() }
        let composer = fixture.composer
        composer.text = "Fix"
        let editor = KeyboardedEditor(text: Binding(get: { composer.text }, set: { composer.text = $0 }), caretRequest: { composer.caretRequest })
        composer.startDictation()
        try await fixture.until { composer.text == "Fix the tests" }
        editor.render()
        #expect(editor.keyboardSawText("Fix the tests"))
    }

    @Test func acceptingDictationKeepsTheTextAndStopsRecording() async throws {
        let fixture = try ComposerFixture(dictation: scripted("the tests"))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "Fix"
        fixture.composer.startDictation()
        try await fixture.until { fixture.composer.text == "Fix the tests" }
        fixture.composer.acceptDictation()
        #expect(fixture.composer.text == "Fix the tests")
        #expect(!fixture.composer.dictation.isRecording)
    }

    @Test func cancellingDictationRestoresTheDraft() async throws {
        let fixture = try ComposerFixture(dictation: scripted("the tests"))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.text = "Fix"
        fixture.composer.startDictation()
        try await fixture.until { fixture.composer.text == "Fix the tests" }
        fixture.composer.cancelDictation()
        #expect(fixture.composer.text == "Fix")
        #expect(!fixture.composer.dictation.isRecording)
    }

    @Test func dictatingIntoAnEmptyDraftLeavesNoLeadingSpace() async throws {
        let fixture = try ComposerFixture(dictation: scripted("Hello there."))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.startDictation()
        try await fixture.until { fixture.composer.text == "Hello there." }
        #expect(fixture.composer.text == "Hello there.")
    }

    @Test func dictationKeepsTheChipsThroughAcceptAndCancel() async throws {
        let fixture = try ComposerFixture(dictation: scripted("the tests"))
        try await fixture.start()
        defer { fixture.stop() }
        let chip = ComposerLineComment(fileName: "a.go", startLine: 1, endLine: 2, content: "x", text: "note")
        fixture.composer.addLineComment(chip)
        fixture.composer.startDictation()
        try await fixture.until { fixture.composer.text == "the tests" }
        #expect(fixture.composer.chips == [.lineComment(chip)])
        fixture.composer.cancelDictation()
        #expect(fixture.composer.chips == [.lineComment(chip)])
        #expect(fixture.composer.text == "")
    }

    @Test func aBusyComposerOffersSendWhileDictating() async throws {
        let fixture = try ComposerFixture(
            chat: ["status": "running"],
            dictation: ScriptedDictationEngine(script: "the tests", wordInterval: .milliseconds(200))
        )
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.composer.primaryAction == .stop)
        fixture.composer.startDictation()
        #expect(fixture.composer.primaryAction == .send)
        fixture.composer.cancelDictation()
    }

    @Test func sendingWhileRecordingAcceptsWhatWasHeard() async throws {
        let fixture = try ComposerFixture(dictation: scripted("Run it"))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.startDictation()
        try await fixture.until { fixture.composer.text == "Run it" }
        await fixture.composer.send()
        #expect(!fixture.composer.dictation.isRecording)
        #expect(fixture.server.calls == [.send(textBody("Run it"))])
        #expect(fixture.composer.text == "")
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.composer.text == "")
    }

    @Test func aDeniedMicrophoneShowsTheErrorAndCancelClearsIt() async throws {
        let fixture = try ComposerFixture(dictation: ScriptedDictationEngine(script: "", failure: .notAllowed))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.composer.startDictation()
        try await fixture.until { !fixture.composer.dictation.isRecording }
        #expect(fixture.composer.dictation.error == .notAllowed)
        fixture.composer.cancelDictation()
        #expect(fixture.composer.dictation.error == nil)
    }
}

@MainActor
@Suite struct NewChatDictationTests {
    @Test func aTranscriptAppendsToTheNewChatDraft() async throws {
        let fixture = try NewChatFixture(dictation: scripted("the tests"))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.model.text = "Fix"
        fixture.model.startDictation()
        try await fixture.until { fixture.model.text == "Fix the tests" }
        #expect(fixture.model.text == "Fix the tests")
        #expect(fixture.model.dictation.isRecording)
    }

    @Test func aTranscriptAndAnInlinePasteReachTheNewChatKeyboard() async throws {
        let fixture = try NewChatFixture(dictation: scripted("the tests"))
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.text = "Fix"
        let editor = KeyboardedEditor(text: Binding(get: { model.text }, set: { model.text = $0 }), caretRequest: { model.caretRequest })
        model.startDictation()
        try await fixture.until { model.text == "Fix the tests" }
        editor.render()
        #expect(editor.keyboardSawText("Fix the tests"))
        model.acceptDictation()
        model.pasteInline(UUID(), text: " now", replacing: 3..<3)
        editor.render()
        #expect(editor.keyboardSawText("Fix now the tests"))
        #expect(editor.keyboardSawCaret(at: 7))
    }

    @Test func cancellingRestoresTheNewChatDraft() async throws {
        let fixture = try NewChatFixture(dictation: scripted("the tests"))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.model.text = "Fix"
        fixture.model.startDictation()
        try await fixture.until { fixture.model.text == "Fix the tests" }
        fixture.model.cancelDictation()
        #expect(fixture.model.text == "Fix")
        #expect(!fixture.model.dictation.isRecording)
    }

    @Test func sendingStopsTheRecording() async throws {
        let fixture = try NewChatFixture(dictation: scripted("Run it"))
        try await fixture.start()
        defer { fixture.stop() }
        fixture.model.startDictation()
        try await fixture.until { fixture.model.text == "Run it" }
        let chat = await fixture.model.send()
        #expect(!fixture.model.dictation.isRecording)
        #expect(chat != nil)
        #expect(fixture.model.text == "Run it")
    }
}
