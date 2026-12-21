#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// `Debug-SmoothStream`: a running chat whose stream sends thinking, then a
/// long markdown answer, in bursts of tokens with pauses between them, as a
/// model behind a busy gateway does. The reveal should run at a steady
/// cadence through the bursts. `-CoderDisableSmoothText` shows the same
/// stream unsmoothed, and `-CoderSmoothStreamLong` sends the answer six
/// times, about 10,000 characters, for profiling, and
/// `-CoderSmoothStreamLongThinking` sends the thinking five times, taller
/// than its preview box, which `-CoderSmoothStreamThinkingPreview` shows
/// (the `preview` thinking mode). `-CoderSmoothStreamFinish`
/// ends the stream with the persisted answer and the chat waiting.
@MainActor
enum SmoothStreamHarness {
    private static let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 72)

    static func model() -> ConversationModel {
        let now = Date()
        let chat = AgentsHarness.chat(72, "Explain the provisioner queue", status: "running", ago: 2, now: now, extra: [:])
        func entry(_ id: Int64, _ role: String, _ content: [[String: Any]]) -> [String: Any] {
            ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": content]
        }
        let history = [
            entry(1, "user", [["type": "text", "text": "How does the provisioner pick up jobs?"]]),
            entry(2, "assistant", [["type": "text", "text": "Provisioner daemons poll coderd for jobs that match their tags. Ask a follow up for the details."]]),
            entry(3, "user", [["type": "text", "text": "Walk me through the queue in detail, with the SQL."]]),
        ]
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": Array(history.reversed()), "queued_messages": [], "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let running = frame([["type": "status", "chat_id": chatID, "status": ["status": "running"]]])
        let bursts = bursts()
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, _ in beforeID == nil ? page : empty },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.text(running)))
                    let task = Task {
                        try? await Task.sleep(for: .milliseconds(600))
                        for burst in bursts {
                            continuation.yield(.frame(.text(burst.frame)))
                            try? await Task.sleep(for: .milliseconds(burst.pauseMs))
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        let cache = QueryCache()
        if ProcessInfo.processInfo.arguments.contains("-CoderSmoothStreamThinkingPreview") {
            cache.setData(.preferenceSettings, as: UserPreferenceSettings.self) { _ in
                UserPreferenceSettings(
                    thinkingDisplayMode: .preview, shellToolDisplayMode: .auto, codeDiffDisplayMode: .auto,
                    collapseAssistantSteps: false, agentChatSendShortcut: .enter
                )
            }
        }
        return ConversationModel(chatID: chatID, service: service, cache: cache, registry: ChatStoreRegistry())
    }

    private static func frame(_ events: [[String: Any]]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
    }

    private static let thinking = """
        **Tracing the job queue** The user wants the acquire path. Start at the \
        provisionerd client, then the SQL that locks a pending job, then how a \
        canceled job is skipped.
        """

    private static let answer = """
        ## How a job reaches a provisioner

        Each provisioner daemon opens a stream to coderd and asks for work. coderd \
        answers with the oldest pending job whose tags the daemon covers. 🚀

        1. The daemon calls `AcquireJob` with its organization and tags.
        2. coderd runs `AcquireProvisionerJob`, which locks one row.
        3. The job moves to running, and the daemon streams logs back.

        ```sql
        UPDATE provisioner_jobs
        SET started_at = @started_at, worker_id = @worker_id
        WHERE id = (
            SELECT id FROM provisioner_jobs AS potential_job
            WHERE potential_job.started_at IS NULL
              AND potential_job.organization_id = @organization_id
            ORDER BY potential_job.created_at
            FOR UPDATE SKIP LOCKED
            LIMIT 1
        )
        RETURNING *;
        ```

        `FOR UPDATE SKIP LOCKED` is what lets many daemons poll at once: a row one \
        daemon holds is invisible to the others, so no two daemons start the same \
        job and nobody waits on a lock.

        ### Canceled and stale jobs

        A canceled job keeps its row but gets `canceled_at`. The acquire query skips \
        it, and a daemon that already runs it sees the cancel on its next heartbeat. \
        Jobs whose daemon disappears are marked failed by the stale job detector \
        after a few minutes without updates.

        - Pending jobs wait in `created_at` order.
        - Tags decide which daemons can take a job.
        - A daemon takes one job at a time.

        That is the whole queue: one table, one locking query, and heartbeats.
        """

    /// Seeded bursts: 1 to 40 tokens at once, then 120 to 900 ms of silence.
    private static func bursts() -> [(frame: String, pauseMs: Int)] {
        var seed: UInt64 = 72
        func next(_ range: ClosedRange<Int>) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return range.lowerBound + Int((seed >> 33) % UInt64(range.count))
        }
        func tokens(_ text: String) -> [String] {
            var result: [String] = []
            var current = ""
            for character in text {
                current.append(character)
                if character == " " || character == "\n" {
                    result.append(current)
                    current = ""
                }
            }
            if !current.isEmpty { result.append(current) }
            return result
        }
        var result: [(String, Int)] = []
        let repeats = ProcessInfo.processInfo.arguments.contains("-CoderSmoothStreamLong") ? 6 : 1
        let fullAnswer = (1...repeats).map { part in
            repeats == 1 ? answer : answer.replacingOccurrences(of: "## How", with: "## Part \(part): How")
                .replacingOccurrences(of: "### Canceled", with: "### Part \(part): Canceled")
        }.joined(separator: "\n\n")
        let thinkingRepeats = ProcessInfo.processInfo.arguments.contains("-CoderSmoothStreamLongThinking") ? 5 : 1
        let fullThinking = (1...thinkingRepeats).map { pass in
            pass == 1 ? thinking : thinking.replacingOccurrences(of: "The user wants", with: "Pass \(pass): the user wants")
        }.joined(separator: "\n\n")
        for (type, text) in [("reasoning", fullThinking), ("text", fullAnswer)] {
            var remaining = tokens(text)[...]
            while !remaining.isEmpty {
                let count = min(remaining.count, next(1...40))
                let chunk = remaining.prefix(count).joined()
                remaining = remaining.dropFirst(count)
                let event: [String: Any] = ["type": "message_part", "chat_id": chatID, "message_part": [
                    "role": "assistant", "part": ["type": type, "text": chunk],
                ]]
                result.append((frame([event]), next(120...900)))
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-CoderSmoothStreamFinish") {
            let message: [String: Any] = [
                "id": 4, "chat_id": chatID, "created_at": AgentsHarness.stamp(Date()), "role": "assistant",
                "content": [["type": "reasoning", "text": thinking], ["type": "text", "text": fullAnswer]],
            ]
            result.append((frame([
                ["type": "message", "chat_id": chatID, "message": message],
                ["type": "status", "chat_id": chatID, "status": ["status": "waiting"]],
            ]), 0))
        }
        return result
    }
}
#endif
