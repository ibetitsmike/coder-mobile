import CoderAPI
import CoderModels
@testable import ConversationFeature
import Foundation
import Testing

@Suite("The new chat page's link parameters (AgentCreatePage.tsx:184-197)")
struct NewChatLinkParsingTests {
    private let buildID = "9e1f6c2a-3b4d-4e5f-8a7b-1c2d3e4f5a6b"

    @Test("The query decodes as URLSearchParams does", arguments: [
        ("prompt=Summarize+my+open+PRs%21", "Summarize my open PRs!"),
        ("prompt=1%2B1", "1+1"),
        ("prompt=a%E2%80%8Bb", "a\u{200B}b"),
        ("prompt=%F0%9F%9A%80%20launch", "🚀 launch"),
        ("prompt=100%25", "100%"),
        ("prompt=50%+off%zz", "50% off%zz"),
        ("prompt=%FF", "\u{FFFD}"),
        ("prompt=line%0Aline", "line\nline"),
        ("prompt=%20%20padded%20%20", "  padded  "),
        ("prompt=a=b", "a=b"),
        ("prompt=first&prompt=second", "first"),
        ("other=1&&prompt=x", "x"),
        ("prompt", ""),
        ("prompt=", ""),
        ("pr%6Fmpt=encoded+name", "encoded name"),
    ])
    func decoding(query: String, prompt: String) {
        #expect(NewChatLink(query: query).prompt == prompt)
    }

    @Test("Missing parameters read as absent")
    func absent() {
        #expect(NewChatLink(query: nil) == NewChatLink())
        #expect(NewChatLink(query: "") == NewChatLink())
        #expect(NewChatLink(query: "Prompt=x&debug=1") == NewChatLink())
    }

    @Test("The text is kept verbatim; whitespace only means no prompt")
    func promptPrefill() {
        #expect(NewChatLink(prompt: "  keep\n spacing ").prefill(debugEnabled: false) == .prompt("  keep\n spacing "))
        #expect(NewChatLink(prompt: " \n\t").prefill(debugEnabled: false) == nil)
        #expect(NewChatLink(prompt: "").prefill(debugEnabled: true) == nil)
        let long = String(repeating: "x", count: 200_000)
        #expect(NewChatLink(prompt: long).prefill(debugEnabled: false) == .prompt(long))
    }

    @Test("A debug link needs a UUID and the experiment, and then wins over the prompt")
    func debugPrefill() {
        let both = NewChatLink(query: "debug_workspace_build=\(buildID)&prompt=hi")
        #expect(both.prefill(debugEnabled: true) == .debugBuild(buildID))
        #expect(both.prefill(debugEnabled: false) == .prompt("hi"))
        #expect(NewChatLink(debugWorkspaceBuildID: "not-a-uuid", prompt: "hi").prefill(debugEnabled: true) == .prompt("hi"))
        #expect(NewChatLink(debugWorkspaceBuildID: "not-a-uuid").prefill(debugEnabled: true) == nil)
        #expect(both.needsExperiments)
        #expect(!NewChatLink(debugWorkspaceBuildID: "not-a-uuid", prompt: "hi").needsExperiments)
        #expect(!NewChatLink(prompt: "hi").needsExperiments)
    }

    @Test("isUUID matches the web's pattern", arguments: [
        ("9e1f6c2a-3b4d-4e5f-8a7b-1c2d3e4f5a6b", true),
        ("9E1F6C2A-3B4D-4E5F-8A7B-1C2D3E4F5A6B", true),
        ("00000000-0000-0000-8000-000000000000", true),
        ("9e1f6c2a-3b4d-6e5f-8a7b-1c2d3e4f5a6b", false),
        ("9e1f6c2a-3b4d-4e5f-ca7b-1c2d3e4f5a6b", false),
        ("9e1f6c2a3b4d4e5f8a7b1c2d3e4f5a6b", false),
        (" 9e1f6c2a-3b4d-4e5f-8a7b-1c2d3e4f5a6b", false),
        ("", false),
    ])
    func uuid(text: String, matches: Bool) {
        #expect(NewChatLink.isUUID(text) == matches)
    }
}

@MainActor
@Suite("A prompt link on the new chat page (AgentCreateForm.tsx:101-115, 1064-1070)")
struct NewChatPromptLinkTests {
    private let link = "Summarize my open pull requests and flag failing checks."

    private func fixture(storage: [String: String] = [:]) throws -> NewChatFixture {
        try NewChatFixture(storage: storage, linkPrompt: link.replacing(" and", with: "\u{200B} and"))
    }

    @Test("The page opens with the link's text, without hidden characters, and the caution")
    func opens() throws {
        let model = try fixture(storage: [NewChatModel.draftKey: "draft the user typed earlier"]).model
        #expect(model.text == link)
        #expect(model.hiddenCharactersNotice == "Hidden characters were removed from the shared text.")
        #expect(model.linkPromptWarning == "Use caution before running this prompt. Malicious content could trick Coder Agents into attempting harmful actions or sharing your data.")
        #expect(model.debugPrefill == nil)
    }

    @Test("Nothing is created until Send, and Send sends the link's text")
    func neverAutoSends() async throws {
        let fixture = try fixture()
        let model = fixture.model
        try await fixture.start()
        defer { fixture.stop() }
        try await fixture.until { model.canSend }
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.createBody == nil)
        #expect(!fixture.server.calls.contains { $0.hasPrefix("create ") || $0.hasPrefix("send ") })
        _ = await model.send()
        let body = try #require(fixture.createBody)
        let request = try #require(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        #expect(request["content"] as? [[String: String]] == [["type": "text", "text": link]])
    }

    @Test("The stored draft is neither read nor written, through edits and the send")
    func draftUntouched() async throws {
        let fixture = try fixture(storage: [NewChatModel.draftKey: "draft the user typed earlier"])
        let model = fixture.model
        try await fixture.start()
        defer { fixture.stop() }
        model.text += " Skip drafts."
        _ = await model.send()
        #expect(fixture.createBody != nil)
        #expect(fixture.storageAccess.entries.filter { $0.hasSuffix(" \(NewChatModel.draftKey)") }.isEmpty)
        #expect(fixture.storage.read(NewChatModel.draftKey) == "draft the user typed earlier")
    }

    @Test("The caution stays after an edit, and Discard brings the user's own draft back")
    func discard() throws {
        let fixture = try fixture(storage: [NewChatModel.draftKey: "draft the user typed earlier"])
        let model = fixture.model
        model.text = link + "!"
        model.chips = [.skill(source: .personal, name: "review")]
        #expect(model.linkPromptWarning != nil)
        model.discardLinkPrompt()
        #expect(model.linkPromptWarning == nil)
        #expect(model.text == "draft the user typed earlier")
        #expect(model.chips.isEmpty)
        #expect(fixture.storage.read(NewChatModel.draftKey) == "draft the user typed earlier")
        model.text += ", and more"
        #expect(fixture.storage.read(NewChatModel.draftKey) == "draft the user typed earlier, and more")
    }

    @Test("A failed send keeps the text and the caution")
    func failedSend() async throws {
        let fixture = try fixture()
        let model = fixture.model
        fixture.server.fail("create", with: APIError.http(status: 500, response: nil, body: nil))
        try await fixture.start()
        defer { fixture.stop() }
        #expect(await model.send() == nil)
        #expect(fixture.createBody != nil)
        #expect(model.text == link)
        #expect(model.linkPromptWarning != nil)
    }

    @Test("A debug build wins over a prompt link")
    func debugWins() throws {
        let model = try NewChatFixture(debugBuildID: "9e1f6c2a-3b4d-4e5f-8a7b-1c2d3e4f5a6b", linkPrompt: link).model
        #expect(model.linkPrompt == nil)
        #expect(model.linkPromptWarning == nil)
        #expect(model.text.isEmpty)
        #expect(model.debugPrefill == .loading)
    }

    @Test("Without a link the page has no caution")
    func plainPage() throws {
        let model = try NewChatFixture().model
        model.text = "anything"
        #expect(model.linkPromptWarning == nil)
    }
}
