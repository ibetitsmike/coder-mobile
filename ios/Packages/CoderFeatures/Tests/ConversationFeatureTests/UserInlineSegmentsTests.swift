import CoderModels
import Foundation
import Testing

@testable import ConversationFeature

@Suite struct UserInlineSegmentsTests {
    private let reviewer = ChatSkillInvocationPart(skillName: "reviewer", skillSource: .personal)
    private let reference = ChatFileReferencePart(fileName: "provisionerd/runner.go", startLine: 4, endLine: 9, content: "")

    @Test func skillAndFileChipsKeepTheirPlaceBetweenTexts() {
        let blocks = parseMessageContent([
            .skillInvocation(reviewer),
            .fileReference(reference),
            .text(ChatTextPart(text: "Reply with exactly: six")),
            .skillInvocation(ChatSkillInvocationPart(skillName: "deploy", skillSource: .org)),
        ]).blocks
        #expect(userInlineSegments(blocks) == [
            .chips([.skill(reviewer), .fileReference(reference)]),
            .text("Reply with exactly: six"),
            .chips([.skill(ChatSkillInvocationPart(skillName: "deploy", skillSource: .org))]),
        ])
    }

    @Test func blankTextBetweenChipsDropsAndTextsMerge() {
        let blocks: [RenderBlock] = [
            .skillInvocation(reviewer),
            .response(text: " "),
            .skillInvocation(reviewer),
            .response(text: "a"),
            .response(text: "b"),
        ]
        #expect(userInlineSegments(blocks) == [
            .chips([.skill(reviewer), .skill(reviewer)]),
            .text("ab"),
        ])
    }

    @Test func chipTextIsTheAliasOrTheFileTitle() {
        #expect(UserInlineChip.skill(reviewer).text == "/personal/reviewer")
        #expect(UserInlineChip.fileReference(reference).text == "provisionerd/runner.go:L4-L9")
        let oneLine = ChatFileReferencePart(fileName: "a.go", startLine: 3, endLine: 3, content: "")
        #expect(UserInlineChip.fileReference(oneLine).text == "a.go:L3")
    }

    @Test func copyTextSpellsChipsOutInOrder() {
        let segments: [UserInlineSegment] = [
            .chips([.skill(reviewer)]),
            .text("Reply with exactly: six\n"),
        ]
        #expect(userInlineCopyText(segments) == "/personal/reviewer Reply with exactly: six")
    }

    @Test func queuedPreviewShowsTheSkillAlias() {
        let message = ChatQueuedMessage(
            id: 1,
            chatID: "c",
            content: [
                .skillInvocation(ChatSkillInvocationPart(skillName: "release-notes", skillSource: .org)),
                .text(ChatTextPart(text: "Also add a changelog entry")),
            ],
            busyBehavior: .queue,
            createdAt: Timestamp(date: Date())
        )
        let info = QueuedMessageInfo(message)
        #expect(info.previewParts == [.skill(source: .org, name: "release-notes"), .text("Also add a changelog entry")])
        #expect(queuedMessagePreviewText(info) == "/org/release-notes Also add a changelog entry")
    }

    @Test func queuedAsyncAnswerPreviewOmitsTheProtocolLine() {
        let message = ChatQueuedMessage(
            id: 1, chatID: "c",
            content: [.text(ChatTextPart(text: asyncAnswerPrefix("q") + "Use Postgres"))],
            busyBehavior: .queue, createdAt: Timestamp(date: Date())
        )
        #expect(queuedMessagePreviewText(QueuedMessageInfo(message)) == "Use Postgres")
    }
}
