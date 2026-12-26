import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// The assistant half of `hasCopyableContent` (`messageHelpers.ts:187-196`).
@Suite("Copy message under an answer")
struct AnswerCopyTests {
    let fx = WorkingFixture()

    private func copyText(_ parts: [ChatMessagePart]) throws -> String? {
        let row = try #require(fx.group([fx.user("Go"), fx.message(.assistant, parts, fx.at(1))]).rows.last)
        guard case .message(let entry, _, _) = row else { return nil }
        return answerCopyText(entry.parsed)
    }

    @Test func anAnswerThatEndsInTextCopiesTheWholeMessage() throws {
        #expect(try copyText([fx.text("**Done.**")]) == "**Done.**")
        let split = try #require(try copyText([fx.text("Before."), fx.call("a", fx.at(1), name: "execute"), fx.text("After.")]))
        #expect(split.contains("Before.") && split.contains("After."))
        let source = ChatMessagePart.source(ChatSourcePart(url: "https://go.dev", title: "Go"))
        #expect(try copyText([fx.text("Cited."), source]) == "Cited.")
    }

    @Test func aToolCardAFileOrBlankTextLeavesNothingToCopy() throws {
        #expect(try copyText([fx.text("Running."), fx.call("a", fx.at(1), name: "execute")]) == nil)
        #expect(try copyText([fx.text("Here."), .file(ChatFilePart(mediaType: "image/png", fileID: "f1"))]) == nil)
        var blank = ParsedMessageContent()
        blank.markdown = " \n"
        blank.blocks = [.response(text: " \n")]
        #expect(answerCopyText(blank) == nil)
    }
}
