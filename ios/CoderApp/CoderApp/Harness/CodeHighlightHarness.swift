#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Fenced code blocks highlighted by shiki: a user bubble with a shell
/// block, then Go, TypeScript, Swift, JSON and a diff, an unknown language
/// and a block with no language, which stay plain, and a Mermaid block,
/// drawn as a diagram.
/// `-Streaming` grows a Go block by a line every 60 ms, faster than the
/// 150 ms re-highlight, so mid-way it shows colors with a plain tail.
@MainActor
enum CodeHighlightHarness {
    nonisolated static let screenIDs = ["Debug-Markdown-CodeHighlight", "Debug-Markdown-CodeHighlight-Streaming"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        return AnyView(HarnessConversation(model: id.hasSuffix("-Streaming") ? streamingModel() : staticModel()))
    }

    private static func staticModel() -> ConversationModel {
        let now = Date()
        let n = 56
        let chat = AgentsHarness.chat(n, "Add a health check", status: "waiting", ago: 3, now: now, extra: [:])
        return ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": userText]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [["type": "text", "text": answer]]),
        ])
    }

    private static let userText = """
    The probe fails with this:

    ```sh
    curl -fsS http://localhost:8080/healthz || echo "down: $?"
    ```
    """

    private static let answer = """
    Add the handler and register it:

    ```go
    // Healthz reports whether the server is up.
    func (s *Server) Healthz(w http.ResponseWriter, _ *http.Request) {
    \tw.WriteHeader(http.StatusOK)
    \t_, _ = fmt.Fprintf(w, "ok %d\\n", 200)
    }
    ```

    The web client polls it:

    ```ts
    export async function healthy(url: string): Promise<boolean> {
    \tconst res = await fetch(`${url}/healthz`, { cache: "no-store" });
    \treturn res.ok;
    }
    ```

    ```swift
    struct Health: Decodable { let ok: Bool }
    let health = try await client.get(Health.self, path: "/healthz")
    ```

    ```json
    { "status": "ok", "uptime": 3600, "checks": ["db", "cache"], "degraded": false }
    ```

    ```diff
    -\tmux.HandleFunc("/health", oldHealth)
    +\tmux.HandleFunc("/healthz", s.Healthz)
    ```

    ```notalang
    unknown languages stay plain
    ```

    ```
    no language is plain text
    ```

    ```mermaid
    graph TD; probe-->healthz
    ```
    """

    private static func streamingModel() -> ConversationModel {
        let now = Date()
        let n = 57
        let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", n)
        let chat = AgentsHarness.chat(n, "Write the retry helper", status: "running", ago: 1, now: now, extra: [:])
        let history = [
            ToolMediaHarness.message(n, 1, "user", now, -30, [["type": "text", "text": "Write a retry helper in Go."]]),
        ]
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": history, "queued_messages": [], "has_more": false,
        ])
        func frame(_ events: [[String: Any]]) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
        }
        let running = frame([["type": "status", "chat_id": chatID, "status": ["status": "running"]]])
        var lines = ["Here is the helper:\n\n```go\n", "package retry\n\n", "import (\n\t\"context\"\n\t\"time\"\n)\n\n"]
        for step in 1...40 {
            lines.append("// Step\(step) waits \(step * 10) ms, then calls fn again.\n")
            lines.append("func Step\(step)(ctx context.Context, fn func() error) error {\n")
            lines.append("\tselect {\n\tcase <-ctx.Done():\n\t\treturn ctx.Err()\n")
            lines.append("\tcase <-time.After(\(step * 10) * time.Millisecond):\n\t\treturn fn()\n\t}\n}\n\n")
        }
        let deltas = lines.map { text in
            frame([["type": "message_part", "chat_id": chatID, "message_part": [
                "role": "assistant", "part": ["type": "text", "text": text],
            ]]])
        }
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.text(running)))
                    let task = Task {
                        for delta in deltas {
                            try? await Task.sleep(for: .milliseconds(60))
                            continuation.yield(.frame(.text(delta)))
                        }
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }
}
#endif
