import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

private func entries(_ messages: String) throws -> [ParsedMessageEntry] {
    let decoded = try WireJSON.decoder.decode([ChatMessage].self, from: Data(messages.utf8))
    return parseMessagesWithMergedTools(decoded)
}

private func message(_ id: Int, _ role: String, _ parts: String) -> String {
    #"{"id":\#(id),"chat_id":"c","created_at":"2026-11-20T10:00:0\#(id)Z","role":"\#(role)","content":[\#(parts)]}"#
}

private func text(_ value: String) -> String { #"{"type":"text","text":"\#(value)"}"# }

private func call(_ id: String, _ name: String, _ args: String) -> String {
    #"{"type":"tool-call","tool_call_id":"\#(id)","tool_name":"\#(name)","args":\#(args)}"#
}

private func result(_ id: String, _ name: String, _ value: String) -> String {
    #"{"type":"tool-result","tool_call_id":"\#(id)","tool_name":"\#(name)","result":\#(value)}"#
}

@Suite struct VoiceTurnTests {
    @Test func theAnswerIsTheTextAfterTheLastToolThenOneLineForTheTools() throws {
        let turn = try entries("[" + [
            message(1, "user", text("Fix the flaky test.")),
            message(2, "assistant", text("Reproducing it first.") + "," + call("t1", "execute", #"{"command":"go test ./provisionerd -count=50"}"#)),
            message(3, "tool", result("t1", "execute", #"{"output":"FAIL","exit_code":1}"#)),
            message(4, "assistant", call("t2", "edit_files", #"{"files":[{"path":"runner.go","edits":[{"search":"a","replace":"b"}]}]}"#)
                + "," + call("t3", "write_file", #"{"path":"runner_test.go","content":"package x"}"#)),
            message(5, "tool", result("t2", "edit_files", #"{"files":[]}"#) + "," + result("t3", "write_file", #"{}"#)),
            message(6, "assistant", text("Fixed. See [the diff](https://x.test).")),
        ].joined(separator: ",") + "]")
        let reading = voiceTurnReading(turn)
        #expect(reading.utterances == ["Fixed. See the diff.", "Ran 3 steps, changed 2 files."])
        #expect(reading.question == nil)
    }

    @Test func aTurnWithoutToolsIsReadWhole() throws {
        let turn = try entries("[" + [
            message(1, "user", text("Old question")),
            message(2, "assistant", text("Old answer")),
            message(3, "user", text("Hi")),
            message(4, "assistant", text("Hello there.")),
        ].joined(separator: ",") + "]")
        #expect(voiceTurnReading(turn).utterances == ["Hello there."])
    }

    @Test func aQuestionCardIsPassedOnAndAPlanAsksForATap() throws {
        let question = #"{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}]}"#
        let turn = try entries("[" + [
            message(1, "user", text("Plan it")),
            message(2, "assistant", call("p", "propose_plan", #"{"path":"PLAN.md"}"#) + "," + call("q", "ask_user_question", question)),
            message(3, "tool", result("p", "propose_plan", ##"{"content":"# Plan"}"##) + "," + result("q", "ask_user_question", #"{}"#)),
        ].joined(separator: ",") + "]")
        let reading = voiceTurnReading(turn)
        #expect(reading.utterances == ["The plan is ready. Tap Implement to approve it."])
        #expect(reading.question?.toolID == "q")
        #expect(reading.question?.isOpen == true)
        #expect(reading.question?.questions.first?.options.map(\.label) == ["Postgres"])
    }

    @Test func aStartedCommandIsNamedByItsLeadingWords() {
        let tool = MergedTool(
            id: "t", name: "execute", args: .object(["command": .string("go test ./provisionerd -count=200")]),
            result: nil, isError: false, status: .running
        )
        #expect(voiceStepLine(tool, context: ToolPresentationContext()) == "Running go test")
    }

    @Test func secretQuestionsAreNotPassedToVoice() throws {
        let plain = #"{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}]}"#
        let secret = #"{"questions":[{"header":"Store","question":"Which database?","secret":true,"options":[{"label":"Postgres","description":""}]}]}"#
        let redacted = #"{"questions":[{"header":"Store","question":"Which database?","secret":"[REDACTED]","options":[{"label":"Postgres","description":""}]}]}"#
        let falseSecret = #"{"questions":[{"header":"Store","question":"Which database?","secret":false,"options":[{"label":"Postgres","description":""}]}]}"#
        let resultSecret = #"{"output":{"questions":[{"header":"Store","question":"Which database?","secret":true,"options":[{"label":"Postgres","description":""}]}]}}"#
        let cases = [
            (secret, "{}", true),
            (redacted, "{}", true),
            (plain, resultSecret, true),
            (falseSecret, "{}", false),
            (plain, "{}", false),
        ]
        for (args, resultValue, isSecret) in cases {
            let turn = try entries("[" + [
                message(1, "user", text("Ask")),
                message(2, "assistant", call("q", "ask_user_question", args)),
                message(3, "tool", result("q", "ask_user_question", resultValue)),
            ].joined(separator: ",") + "]")
            let reading = voiceTurnReading(turn)
            let secretLine = L10n.string("voice.question.secret")
            #expect(reading.asksForSecret == isSecret)
            if isSecret {
                #expect(reading.question == nil)
                #expect(reading.utterances == ["Which database?", secretLine])
            } else {
                #expect(reading.question?.isSecret == false)
                #expect(!reading.utterances.contains(secretLine))
            }
        }
    }

    @Test func anOlderSecretQuestionIsNotReadAgain() throws {
        let args = #"{"questions":[{"header":"Store","question":"Which database?","secret":true,"options":[{"label":"Postgres","description":""}]}],"async":true}"#
        let turn = try entries("[" + [
            message(1, "user", text("Ask")),
            message(2, "assistant", call("q", "ask_user_question", args)),
            message(3, "tool", result("q", "ask_user_question", args)),
            message(4, "user", text("Continue")),
            message(5, "assistant", text("Done.")),
        ].joined(separator: ",") + "]")
        let reading = voiceTurnReading(turn)
        #expect(reading.question == nil)
        #expect(!reading.asksForSecret)
        #expect(reading.utterances == ["Done."])
    }

    @Test func anAsyncQuestionIsPassedOnlyWhenItIsFresh() throws {
        let args = #"{"questions":[{"header":"Store","question":"Which database?","options":[{"label":"Postgres","description":""}]}],"async":true}"#
        let fresh = try entries("[" + [
            message(1, "user", text("Ask")),
            message(2, "assistant", call("q", "ask_user_question", args)),
            message(3, "tool", result("q", "ask_user_question", args)),
        ].joined(separator: ",") + "]")
        #expect(voiceTurnReading(fresh).question?.toolID == "q")

        let older = try entries("[" + [
            message(1, "user", text("Ask")),
            message(2, "assistant", call("q", "ask_user_question", args)),
            message(3, "tool", result("q", "ask_user_question", args)),
            message(4, "user", text("Continue")),
            message(5, "assistant", text("Done.")),
        ].joined(separator: ",") + "]")
        let reading = voiceTurnReading(older)
        #expect(reading.question == nil)
        #expect(!reading.asksForSecret)
    }
}
