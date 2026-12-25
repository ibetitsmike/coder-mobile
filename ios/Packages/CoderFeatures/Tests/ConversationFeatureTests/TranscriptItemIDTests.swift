import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// The collection view aborts the app when two items share an ID.
@Suite("Transcript item IDs")
struct TranscriptItemIDTests {
    let fx = WorkingFixture()

    private func ids(_ layout: GroupedLayout, _ keys: LiveBlockKeys) -> [String] {
        layout.items.map { item in
            switch item {
            case .slice(let slice): slice.key
            case .block(let block): keys.itemKey(for: block)
            }
        }
    }

    private func answer(_ value: String) -> ChatMessage { fx.message(.assistant, [fx.text(value)]) }

    @Test("An older block does not take the key of the block that was live before it loaded")
    func pagedBlockAfterReconnect() {
        let older = fx.step("a", 1, 2) + [answer("First.")]
        let live = fx.step("b", 3, 4)
        let later = [answer("Second.")]
        let missed = fx.step("c", 6, 7) + [answer("Third.")]
        var keys = LiveBlockKeys()
        func show(_ messages: [ChatMessage], _ parts: [ChatMessagePart], stream: Double) -> [String] {
            let layout = fx.groupLive(messages, parts) { $0.hasMoreMessages = true }
            keys = keys.settled(with: layout.blocks, streamStartedAt: fx.at(stream))
            return ids(layout, keys)
        }
        let first = show(live, [], stream: 5)
        #expect(first.first == "working:live:head:0")
        // The live block keeps its key when an earlier block of the turn loads.
        #expect(show(older + live, [], stream: 5).contains("working:live:head:0"))
        _ = show(older + live + later, [fx.call("c", fx.at(6))], stream: 5)
        // The app was suspended while the streamed step was saved.
        let last = show(older + live + later + missed, [fx.call("d", fx.at(21))], stream: 20)
        #expect(Set(last).count == last.count, "\(last)")
        #expect(last.contains("working:live:head:0"))
    }

    @Test("A live block does not take a completed block's key once older messages are gone")
    func liveBlockAfterReload() {
        let older = fx.step("a", 1, 2) + [answer("First.")]
        let live = fx.step("b", 3, 4)
        var keys = LiveBlockKeys()
        func show(_ messages: [ChatMessage], _ parts: [ChatMessagePart]) -> [String] {
            let layout = fx.groupLive(messages, parts) { $0.hasMoreMessages = true }
            keys = keys.settled(with: layout.blocks, streamStartedAt: fx.at(5))
            return ids(layout, keys)
        }
        _ = show(live, [])
        _ = show(older + live, [])
        let reloaded = live + [answer("Second.")]
        let last = show(reloaded, [fx.call("c", fx.at(6))])
        #expect(Set(last).count == last.count, "\(last)")
        // The next render keeps the keys.
        #expect(show(reloaded, [fx.call("c", fx.at(6))]) == last)
    }

    @Test("Narration and work on either side of a question in one message are two blocks")
    func narrationBesideWork() {
        let question = fx.call("q", fx.at(1), name: "ask_user_question")
        let layout = fx.group([
            fx.user("Go"), fx.message(.assistant, [fx.narration("Looking."), question, fx.call("a", fx.at(2))]),
            fx.message(.assistant, [fx.narration("One."), fx.call("r", fx.at(1), name: "ask_user_question"), fx.narration("Two.")]),
        ])
        let all = ids(layout, LiveBlockKeys())
        #expect(Set(all).count == all.count, "\(all)")
    }

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    /// Paging, reloads, reconnects and turn ends in any order.
    @Test("Item IDs stay unique through a long chat", arguments: 0..<100)
    func random(seed: Int) {
        var random = Random(state: UInt64(seed) &* 7919 &+ 1)
        var clock = 0.0
        func tick() -> Double { clock += 1; return clock }
        var history: [ChatMessage] = []
        func grow() {
            let id = "t\(history.count)"
            switch Int.random(in: 0..<10, using: &random) {
            case 0: history.append(fx.user("Go"))
            case 1, 2: history.append(answer("Text."))
            case 3: history.append(fx.message(.assistant, [
                fx.narration("Look."), fx.call("q\(id)", fx.at(tick()), name: "ask_user_question"), fx.call(id, fx.at(tick())),
            ]))
            case 4: history.append(fx.message(.assistant, [fx.reasoning("Hm."), fx.text("So."), fx.call(id, fx.at(tick()))]))
            default: history += fx.step(id, tick(), tick())
            }
        }
        for _ in 0..<12 { grow() }
        var from = 9
        var stream = tick()
        var parts: [ChatMessagePart] = []
        var keys = LiveBlockKeys()
        for step in 0..<40 {
            switch Int.random(in: 0..<8, using: &random) {
            case 0: from = max(0, from - 3)
            case 1: from = min(history.count - 1, from + 4)
            case 2: stream = tick(); parts = []
            case 3: parts.append(fx.call("live\(step)", fx.at(tick())))
            case 4: parts.append(fx.text("More."))
            default: grow(); parts = []
            }
            let isWorking = Int.random(in: 0..<6, using: &random) > 0
            let messages = Array(history[from...])
            let layout = isWorking
                ? fx.groupLive(messages, parts) { $0.hasMoreMessages = from > 0 }
                : fx.group(messages) { $0.hasMoreMessages = from > 0 }
            keys = keys.settled(with: layout.blocks, streamStartedAt: isWorking ? fx.at(stream) : nil)
            let all = ids(layout, keys)
            #expect(Set(all).count == all.count, "step \(step): \(all)")
            if Set(all).count != all.count { return }
        }
    }
}
