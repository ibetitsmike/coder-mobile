#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import DesignKit
import Foundation
import QueryCache
import SwiftUI

/// `Debug-StreamPerf`: the hundred-turn chat of `Debug-RegularLongChat`
/// streams a long reply at a steady rate, one token per WebSocket message:
/// thinking, about 20,000 characters of Markdown prose, a 300-line code
/// block, then a `write_file` call whose arguments stream as JSON deltas.
/// Each second it prints the main thread's frames and busy time
/// (`Probe stream ...`) and the time in each probed span
/// (`StreamSpans ...`).
///
/// `-CoderStreamRate <characters per second>` (default 400) and
/// `-CoderStreamPhases <thinking,prose,code,tool>` (default all, in that
/// order) shape the stream.
@MainActor
enum StreamPerfHarness {
    private static let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 12)

    static func model() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(12, "Profile the provisioner queue", status: "running", ago: 30, now: now, extra: [:])
        var history = LongConversationHarness.regularPerfHistory(now: now)
        history.append([
            "id": Int64(history.count + 1), "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": "user",
            "content": [["type": "text", "text": "Write up the whole queue redesign, with the new claim loop and the file."]],
        ])
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let rate = max(50, UserDefaults.standard.integer(forKey: "CoderStreamRate").nonZero ?? 400)
        let phases = (UserDefaults.standard.string(forKey: "CoderStreamPhases") ?? "thinking,prose,code,tool")
            .split(separator: ",").map(String.init)
        let running = frame([["type": "status", "chat_id": chatID, "status": ["status": "running"]]])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.text(running)))
                    let task = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(4))
                        await stream(phases.compactMap(phase(named:)), rate: rate, into: continuation)
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    private struct Phase {
        var name: String
        var tokens: [String]
        var event: (String) -> [String: Any]
    }

    /// Sends the phases' tokens at `rate` characters per second, measuring
    /// one-second windows.
    private static func stream(_ plan: [Phase], rate: Int, into continuation: AsyncStream<RealtimeEvent>.Continuation) async {
        let clock = ContinuousClock()
        let start = clock.now
        var sent = 0
        var windowIndex = 0
        var windowEnd = start + .seconds(1)
        func beginWindow() {
            StreamPerfSpans.isActive = true
            _ = StreamPerfSpans.drain()
            TranscriptPerfProbe.shared.begin()
        }
        func endWindow(_ phase: String) {
            windowIndex += 1
            TranscriptPerfProbe.shared.end("stream t=\(windowIndex) phase=\(phase) sent=\(sent)")
            print(spansLine(t: windowIndex, phase: phase))
        }
        beginWindow()
        for phase in plan {
            for token in phase.tokens {
                // Holds each token until the steady rate reaches it.
                let due = start + .milliseconds(sent * 1000 / rate)
                while clock.now < due {
                    if clock.now >= windowEnd {
                        endWindow(phase.name)
                        windowEnd = windowEnd + .seconds(1)
                        beginWindow()
                    }
                    try? await Task.sleep(until: min(due, windowEnd))
                    if Task.isCancelled { return }
                }
                continuation.yield(.frame(.text(frame([phase.event(token)]))))
                sent += token.utf16.count
            }
        }
        try? await Task.sleep(until: windowEnd)
        endWindow("end")
        StreamPerfSpans.isActive = false
        print("Probe done")
    }

    private static func spansLine(t: Int, phase: String) -> String {
        let totals = StreamPerfSpans.drain().sorted { $0.key < $1.key }
        let fields = totals.map { name, total in
            var field = "\(name)=" + String(format: "%.1f/%d/%.1f", total.mainMs, total.mainCount, total.mainMaxMs)
            if total.otherCount > 0 { field += String(format: "/off=%.1f/%d", total.otherMs, total.otherCount) }
            return field
        }
        return "StreamSpans t=\(t) phase=\(phase) " + fields.joined(separator: " ")
    }

    private static func frame(_ events: [[String: Any]]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
    }

    private static func textEvent(_ type: String) -> (String) -> [String: Any] {
        { chunk in
            ["type": "message_part", "chat_id": chatID, "message_part": [
                "role": "assistant", "part": ["type": type, "text": chunk],
            ]]
        }
    }

    private static func phase(named name: String) -> Phase? {
        switch name {
        case "thinking": Phase(name: name, tokens: tokens(thinking), event: textEvent("reasoning"))
        case "prose": Phase(name: name, tokens: tokens(prose), event: textEvent("text"))
        case "code": Phase(name: name, tokens: tokens(code), event: textEvent("text"))
        case "tool":
            Phase(name: name, tokens: tokens(toolArguments)) { chunk in
                ["type": "message_part", "chat_id": chatID, "message_part": [
                    "role": "assistant", "part": [
                        "type": "tool-call", "tool_call_id": "stream-perf-write", "tool_name": "write_file", "args_delta": chunk,
                    ],
                ]]
            }
        default: nil
        }
    }

    /// Model-sized pieces: up to four characters, split after spaces and
    /// newlines.
    private static func tokens(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == " " || character == "\n" || current.count == 4 {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static let thinking = (1...6).map { pass in
        "Pass \(pass): the claim loop holds `jobs.Lock()` while it decodes the payload, so every runner waits behind the slowest decode. "
            + "Moving the decode out of the lock keeps the claim to one indexed update, and the heartbeat stays as it is."
    }.joined(separator: "\n\n")

    private static let prose: String = {
        let sentence = "The queue drains in **priority order**, but `acquireJob` holds the lock while it decodes the payload, so a slow decode stalls every runner behind it."
        var sections: [String] = []
        var length = 0
        var index = 0
        while length < 20_000 {
            index += 1
            let section = "### Part \(index): the claim path\n\n"
                + Array(repeating: sentence, count: 2).joined(separator: " ") + "\n\n"
                + "Runners poll every second, and the decode takes up to 40 ms for a large plan. " + sentence + "\n\n"
                + (1...3).map { "- Step \($0): keep `jobs.Lock()` to the claim and decode after the update returns." }.joined(separator: "\n")
                + "\n\n"
            sections.append(section)
            length += section.utf16.count
        }
        return sections.joined()
    }()

    private static let goSource = (1...300).map { line in
        "\tif err := q.claim(ctx, runnerIDs[\(line % 7)]); err != nil { return fmt.Errorf(\"claim \(line): %w\", err) }"
    }.joined(separator: "\n")

    private static let code = "The new claim loop:\n\n```go\n" + goSource + "\n```\n\nThat is the whole loop.\n\n"

    /// The path first, as models send it, so the card shows the file while
    /// its content streams.
    private static let toolArguments: String = {
        let content = "package provisionerd\n\nfunc claimAll() error {\n" + goSource + "\n\treturn nil\n}\n"
        let quoted = String(decoding: try! JSONSerialization.data(withJSONObject: [content]), as: UTF8.self).dropFirst().dropLast()
        return "{\"path\":\"provisionerd/queue.go\",\"content\":" + quoted + "}"
    }()
}

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}
#endif
