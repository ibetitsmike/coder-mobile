#if DEBUG
import CoderModels
import CoderRealtime
import ConversationFeature
import Foundation
import QueryCache
import SwiftUI

/// Fenced `mermaid` blocks drawn as diagrams: a wide flowchart, a sequence
/// diagram with an accessible title, a syntax error and an image node, both
/// shown as the error over the source. `-Streaming` streams a flowchart
/// whose fence stays open for a few seconds, so it shows the pending box,
/// then closes it. `-Scrolled` puts a diagram above long answers, for the
/// check that its first render does not move what is on screen.
@MainActor
enum MermaidHarness {
    nonisolated static let screenIDs = ["Debug-Markdown-Mermaid", "Debug-Markdown-Mermaid-Streaming", "Debug-Markdown-Mermaid-Scrolled"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        switch id {
        case "Debug-Markdown-Mermaid-Streaming": return AnyView(HarnessConversation(model: streamingModel()))
        case "Debug-Markdown-Mermaid-Scrolled": return AnyView(HarnessConversation(model: scrolledModel()))
        default: return AnyView(HarnessConversation(model: staticModel()))
        }
    }

    private static func staticModel() -> ConversationModel {
        let now = Date()
        let n = 58
        let chat = AgentsHarness.chat(n, "Draw the deploy flow", status: "waiting", ago: 3, now: now, extra: [:])
        return ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Draw how a deploy runs."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [["type": "text", "text": answer]]),
        ])
    }

    static let flowchart = """
    flowchart LR
      dev[Push to main] --> ci{CI passes?}
      ci -->|yes| build[Build image]
      ci -->|no| fix[Fix and push again]
      build --> stage[Deploy to staging]
      stage --> smoke{Smoke tests}
      smoke -->|pass| prod[Deploy to production]
      smoke -->|fail| rollback[Roll back]
    """

    private static let answer = """
    Here is the pipeline:

    ```mermaid
    \(flowchart)
    ```

    And the hand-off between the services:

    ```mermaid
    sequenceDiagram
      accTitle: Deploy hand-off
      accDescr: The CLI asks coderd to deploy, coderd starts the provisioner and reports back.
      participant CLI
      participant coderd
      participant Provisioner
      CLI->>coderd: POST /deploy
      coderd->>Provisioner: Start job
      Provisioner-->>coderd: Job done
      coderd-->>CLI: 200 OK
    ```

    This one has a typo:

    ```mermaid
    flowchart LR
      A --> 
    ```

    Image nodes are refused:

    ```mermaid
    flowchart TD
      logo@{ img: "https://example.com/logo.png", label: "Logo" }
    ```
    """

    private static func streamingModel() -> ConversationModel {
        let now = Date()
        let n = 59
        let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", n)
        let chat = AgentsHarness.chat(n, "Draw the deploy flow", status: "running", ago: 1, now: now, extra: [:])
        let history = [
            ToolMediaHarness.message(n, 1, "user", now, -30, [["type": "text", "text": "Draw how a deploy runs."]]),
        ]
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": history, "queued_messages": [], "has_more": false,
        ])
        func frame(_ events: [[String: Any]]) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: events), as: UTF8.self)
        }
        func delta(_ text: String) -> String {
            frame([["type": "message_part", "chat_id": chatID, "message_part": [
                "role": "assistant", "part": ["type": "text", "text": text],
            ]]])
        }
        let running = frame([["type": "status", "chat_id": chatID, "status": ["status": "running"]]])
        let lines = (["Here is the pipeline:\n\n```mermaid\n"] + flowchart.split(separator: "\n").map { "\($0)\n" }).map(delta)
        let closing = delta("```\n\nIt rolls back on a failed smoke test.")
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { _, _, _ in page },
            streamEvents: { _, _ in
                AsyncStream { continuation in
                    continuation.yield(.open)
                    continuation.yield(.frame(.text(running)))
                    let task = Task {
                        for line in lines {
                            try? await Task.sleep(for: .milliseconds(150))
                            continuation.yield(.frame(.text(line)))
                        }
                        // The fence stays open for a while, then closes.
                        try? await Task.sleep(for: .seconds(5))
                        continuation.yield(.frame(.text(closing)))
                    }
                    continuation.onTermination = { _ in task.cancel() }
                }
            }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    private static func scrolledModel() -> ConversationModel {
        let now = Date()
        let n = 60
        let chat = AgentsHarness.chat(n, "Draw the deploy flow", status: "waiting", ago: 3, now: now, extra: [:])
        let paragraphs = (1...12).map { "Step \($0): the deploy checks its inputs, waits for the previous stage and records what it did, so a rollback can undo exactly that much." }
        return ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -300, [["type": "text", "text": "Draw how a deploy runs."]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -280, [["type": "text", "text": "Here is the pipeline:\n\n```mermaid\n\(flowchart)\n```"]]),
            ToolMediaHarness.message(n, 3, "user", now, -200, [["type": "text", "text": "Explain each step."]]),
            ToolMediaHarness.message(n, 4, "assistant", now, -180, [["type": "text", "text": paragraphs.joined(separator: "\n\n")]]),
        ])
    }
}
#endif
