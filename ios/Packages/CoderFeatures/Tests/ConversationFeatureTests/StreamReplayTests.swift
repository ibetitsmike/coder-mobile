import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

@MainActor
@Suite("Stream replay")
struct StreamReplayTests {
    @Test("A text turn streams reasoning and text, then commits one durable answer")
    func textTurn() throws {
        let frames = try Fixture.frames("turn-text")
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-text.page"))
        #expect(replay.store.state.syncedSnapshotVersion == 1)

        replay.feed(frames[0...2])
        #expect(replay.messageIDs == [792284])
        #expect(replay.store.state.chatStatus == .running)
        #expect(replay.store.state.streamState == nil)

        var lastText = ""
        for frame in frames[3...8] {
            replay.feed([frame])
            let text = replay.store.state.streamState?.responseText ?? ""
            #expect(text.hasPrefix(lastText), "stream text only grows")
            lastText = text
        }
        #expect(!lastText.isEmpty)
        #expect(replay.transcript.liveStatus.rendersLiveAssistant)

        replay.feed(frames[9...])
        #expect(replay.messageIDs == [792284, 792290])
        #expect(replay.store.state.streamState == nil)
        #expect(replay.store.state.chatStatus == .waiting)
        #expect(!replay.transcript.liveStatus.rendersLiveAssistant)
        #expect(replay.effects.delivered == [792284, 792290])

        let answer = try #require(replay.transcript.parsedMessages.last)
        #expect(answer.message.id == 792290)
        #expect(answer.parsed.markdown == lastText)
    }

    @Test("A tool turn accumulates args deltas and commits every call and result")
    func toolTurn() throws {
        let frames = try Fixture.frames("turn-tools")
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        #expect(replay.store.state.syncedSnapshotVersion == 7)

        replay.feed(frames[0...4])
        let partial = try #require(replay.store.state.streamState?.toolCalls["call_sample_032"])
        #expect(partial.name == "execute")
        #expect(partial.argsRaw?.hasPrefix(#"{"command": "mkdir -p"#) == true)

        replay.feed([frames[5]])
        let full = try #require(replay.store.state.streamState?.toolCalls["call_sample_032"])
        #expect(full.args?["command"]?.stringValue?.hasSuffix("ls -la /tmp/coder-ios-fixture") == true)
        #expect(replay.store.state.streamState?.blocks == [.tool(id: "call_sample_032")])

        // The durable assistant message replaces the streamed call.
        replay.feed([frames[6]])
        #expect(replay.store.state.streamState == nil)
        #expect(replay.messageIDs.contains(792293))

        replay.feed(frames[7...])
        #expect(replay.messageIDs == [792284, 792290, 792291, 792293, 792294, 792298, 792299, 792304, 792305, 792310])
        #expect(replay.store.state.streamState == nil)
        #expect(replay.store.state.chatStatus == .waiting)
        #expect(replay.store.state.syncedSnapshotVersion == 23)

        // Tool messages repeat their result; the assistant message holds the merged card.
        let tools = replay.transcript.parsedMessages.filter { $0.message.role == .assistant }.flatMap(\.parsed.tools)
        #expect(tools.map(\.name) == ["execute", "read_file", "edit_files"])
        #expect(tools.allSatisfy { $0.status == .completed && $0.result != nil })
        #expect(replay.transcript.parsedMessages.last?.parsed.markdown.hasPrefix("Done") == true)
        // Tool messages render no row of their own; consecutive reads group.
        #expect(replay.transcript.rows.map(\.id) == [
            "message:792284", "message:792290", "message:792291", "message:792293",
            "read-file-group:through:792298", "message:792304", "message:792310",
        ])
    }

    @Test("A reconnect mid tool call replays without duplicating messages or tools")
    func reconnectMidTool() throws {
        try assertReconnectMatchesDirect(cutAfter: 13)
    }

    @Test("A reconnect mid text replays without duplicating streamed text")
    func reconnectMidText() throws {
        let tools = try Fixture.frames("turn-tools")
        let reconnect = try Fixture.frames("reconnect")
        let replay = Replay(seed: try Fixture.page("chat-stream", "turn-tools.page"))
        replay.feed(tools[0...31])
        let beforeDrop = try #require(replay.store.state.streamState?.responseText)
        #expect(!beforeDrop.isEmpty)

        replay.controller.handleOpen()
        #expect(replay.store.state.streamState == nil)
        replay.feed(reconnect[0...35])
        let replayed = try #require(replay.store.state.streamState?.responseText)
        #expect(replayed.hasPrefix(beforeDrop))
        #expect(replayed.components(separatedBy: "Done").count == 2)
        try assertReconnectMatchesDirect(cutAfter: 31)
    }

    private func assertReconnectMatchesDirect(cutAfter cut: Int) throws {
        let tools = try Fixture.frames("turn-tools")
        let reconnect = try Fixture.frames("reconnect")
        let page = try Fixture.page("chat-stream", "turn-tools.page")

        let direct = Replay(seed: page)
        direct.feed(tools)

        let resumed = Replay(seed: page)
        resumed.feed(tools[0...cut])
        // The socket drops; the next attempt opens with the version applied
        // so far and replays from there.
        #expect(resumed.store.state.syncedSnapshotVersion >= 7)
        resumed.controller.handleOpen()
        resumed.feed(reconnect)

        #expect(resumed.messageIDs == direct.messageIDs)
        #expect(Set(resumed.messageIDs).count == resumed.messageIDs.count)
        #expect(resumed.store.view.messages == direct.store.view.messages)
        #expect(resumed.store.state.streamState == nil)
        #expect(resumed.store.state.chatStatus == .waiting)
        #expect(resumed.transcript.rows.map(\.id) == direct.transcript.rows.map(\.id))
        let toolIDs = resumed.transcript.parsedMessages
            .filter { $0.message.role == .assistant }
            .flatMap(\.parsed.tools).map(\.id)
        #expect(toolIDs == ["call_sample_032", "call_sample_018", "call_sample_033"])
    }
}
