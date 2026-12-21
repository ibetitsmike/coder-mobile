import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// The bubble's jump neighbors (`ConversationTimeline.tsx:522-551`).
@MainActor
@Suite("User message neighbors")
struct UserMessageNeighborsTests {
    private let fixture = WorkingFixture()

    private func assistant(_ value: String) -> ChatMessage {
        fixture.message(.assistant, [fixture.text(value)])
    }

    private func rows(_ messages: [ChatMessage]) -> [TimelineRow] {
        assignTimelineRows(buildDisplayMessages(parseMessagesWithMergedTools(messages)), hasLiveAssistant: false)
    }

    private func key(_ message: ChatMessage) -> String {
        "message:\(message.id)"
    }

    @Test("The first, middle and last prompts link to the prompts around them, skipping other rows")
    func firstMiddleLast() {
        let first = fixture.user("one")
        let reply = assistant("a")
        let middle = fixture.user("two")
        let last = fixture.user("three")
        let neighbors = userMessageNeighbors(rows([first, reply, middle, assistant("b"), last]))
        #expect(neighbors.count == 3)
        #expect(neighbors[key(first)] == UserMessageNeighbors(previous: nil, next: key(middle)))
        #expect(neighbors[key(middle)] == UserMessageNeighbors(previous: key(first), next: key(last)))
        #expect(neighbors[key(last)] == UserMessageNeighbors(previous: key(middle), next: nil))
        #expect(neighbors[key(reply)] == nil)
        #expect(neighbors.values.allSatisfy { $0.canJump })
    }

    @Test("A single prompt has nothing to jump to")
    func single() throws {
        let only = fixture.user("only")
        let neighbors = userMessageNeighbors(rows([only, assistant("a")]))
        let entry = try #require(neighbors[key(only)])
        #expect(!entry.canJump)
    }

    @Test("The live row is not a prompt")
    func liveRow() {
        let prompt = fixture.user("one")
        let messages = [prompt]
        let rows = assignTimelineRows(buildDisplayMessages(parseMessagesWithMergedTools(messages)), hasLiveAssistant: true)
        #expect(userMessageNeighbors(rows) == [key(prompt): UserMessageNeighbors()])
    }

    @Test("An older page gives the first loaded prompt a previous neighbor")
    func olderPage() {
        let oldest = fixture.user("one")
        let oldReply = assistant("a")
        let prompt = fixture.user("two")
        let reply = assistant("b")
        let latest = fixture.user("three")
        let store = ChatStore(chatID: "c")
        store.batch {
            $0.seed(ChatMessagesResponse(messages: [latest, reply, prompt], queuedMessages: [], hasMore: true, snapshotVersion: 1))
        }
        func transcript() -> ConversationTranscript {
            ConversationTranscript(state: store.state, view: store.view, chat: nil, cachedErrorReason: nil)
        }
        #expect(transcript().userNeighbors[key(prompt)] == UserMessageNeighbors(previous: nil, next: key(latest)))

        let version = store.state.historyResetVersion
        let applied = store.batchResult {
            $0.applyOlderPage(
                ChatMessagesResponse(messages: [oldReply, oldest], queuedMessages: [], hasMore: false),
                requestedAtResetVersion: version
            )
        }
        #expect(applied)
        let neighbors = transcript().userNeighbors
        #expect(neighbors[key(prompt)] == UserMessageNeighbors(previous: key(oldest), next: key(latest)))
        #expect(neighbors[key(oldest)] == UserMessageNeighbors(previous: nil, next: key(prompt)))
    }
}
