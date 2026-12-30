import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private let plainQuestionArgs = #"{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}]}"#
private let otherPlainQuestionArgs = #"{"questions":[{"header":"Store","question":"Which region?","options":[{"label":"Postgres","description":""}]}]}"#
private let secretQuestionArgs = #"{"questions":[{"header":"Store","question":"Which database?","secret":true,"options":[{"label":"Postgres","description":""}]}]}"#
private let redactedQuestionArgs = #"{"questions":[{"header":"Store","question":"Which database?","secret":"[REDACTED]","options":[{"label":"Postgres","description":""}]}]}"#
private let falseSecretQuestionArgs = #"{"questions":[{"header":"Store","question":"Which database?","secret":false,"options":[{"label":"Postgres","description":""}]}]}"#
private let resultWithSecret = #"{"output":{"questions":[{"header":"Store","question":"Which database?","secret":true,"options":[{"label":"Postgres","description":""}]}]}}"#

private func secretMessage(_ id: Int, _ role: String, _ parts: String...) -> String {
    #"{"id":\#(id),"chat_id":"c","created_at":"2026-11-20T10:00:0\#(id)Z","role":"\#(role)","content":[\#(parts.joined(separator: ","))]}"#
}

private func secretCall(_ id: String, _ args: String) -> String {
    #"{"type":"tool-call","tool_call_id":"\#(id)","tool_name":"ask_user_question","args":\#(args)}"#
}

private func secretResult(_ id: String, _ value: String = "{}") -> String {
    #"{"type":"tool-result","tool_call_id":"\#(id)","tool_name":"ask_user_question","result":\#(value)}"#
}

private func decodeSecretMessages(_ rows: [String]) throws -> [ChatMessage] {
    try WireJSON.decoder.decode([ChatMessage].self, from: Data(("[" + rows.joined(separator: ",") + "]").utf8))
}

private func secretMessages(_ args: String, result: String? = nil) throws -> [ChatMessage] {
    var rows = [secretMessage(1, "assistant", secretCall("q", args))]
    if let result {
        rows.append(secretMessage(2, "tool", secretResult("q", result)))
    }
    return try decodeSecretMessages(rows)
}

@MainActor
@Suite struct SecretQuestionTests {
    private func check(_ messages: [ChatMessage], secret: Bool) async throws {
        let entries = parseMessagesWithMergedTools(messages)
        let form = try #require(openQuestions(entries, timeline: buildAskUserQuestionTimeline(entries))?.form)
        #expect(form.isSecret == secret)

        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.composer.canEditAnswer(to: form) == !secret)

        guard case .question(let asked)? = pendingInput(messages) else {
            Issue.record("no pending question")
            return
        }
        #expect(asked.text == "Which database?")
        #expect((asked.single != nil) == !secret)
    }

    @Test func secretTrueInTheArgumentsBlocksPhoneAnswers() async throws {
        try await check(secretMessages(secretQuestionArgs), secret: true)
    }

    @Test func aRedactedMarkerInTheArgumentsBlocksPhoneAnswers() async throws {
        try await check(secretMessages(redactedQuestionArgs), secret: true)
    }

    @Test func aSecretFlagOnlyInTheResultBlocksPhoneAnswers() async throws {
        try await check(secretMessages(plainQuestionArgs, result: resultWithSecret), secret: true)
    }

    @Test func falseAndAbsentSecretFlagsKeepPhoneAnswers() async throws {
        try await check(secretMessages(falseSecretQuestionArgs), secret: false)
        try await check(secretMessages(plainQuestionArgs), secret: false)
    }

    @Test func aSecretInAnyGatheredQuestionMakesTheGatheredFormSecret() throws {
        let messages = try decodeSecretMessages([
            secretMessage(1, "assistant", secretCall("first", secretQuestionArgs)),
            secretMessage(2, "tool", secretResult("first")),
            secretMessage(3, "assistant", secretCall("second", otherPlainQuestionArgs)),
            secretMessage(4, "tool", secretResult("second")),
        ])
        let entries = parseMessagesWithMergedTools(messages)
        let form = try #require(openQuestions(entries, timeline: buildAskUserQuestionTimeline(entries))?.form)
        #expect(form.questions.count == 2)
        #expect(form.isSecret)
    }
}
