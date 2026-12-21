#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import SwiftUI

/// A chat whose workspace has a wildcard host: `localhost`, `127.0.0.1`
/// and HTTPS links, and an image, lead to the forwarded ports while their
/// text stays as typed. The advisor card keeps `localhost`, as tools do on
/// the web; tap it open to see.
@MainActor
enum LocalhostLinksHarness {
    nonisolated static let screenIDs = ["Debug-Markdown-LocalhostLinks"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let now = Date()
        let n = 55
        let chat = AgentsHarness.chat(n, "Start the dev server", status: "waiting", ago: 4, now: now, extra: [:])
        let model = ToolMediaHarness.model(n, chat, [
            ToolMediaHarness.message(n, 1, "user", now, -120, [["type": "text", "text": "Is http://localhost:5173 up yet?"]]),
            ToolMediaHarness.message(n, 2, "assistant", now, -100, [
                ["type": "text", "text": answer],
                ["type": "tool-call", "tool_call_id": "adv1", "tool_name": "advisor", "args": ["question": "Should the API stay on http://localhost:8080?"]],
                ["type": "tool-result", "tool_call_id": "adv1", "tool_name": "advisor", "result": [
                    "advice": "Keep it on http://localhost:8080/healthz and proxy it from the app.",
                ]],
            ]),
        ])
        model.portForward.host = PortForwardHost(
            wildcardHostname: "*.apps.coder.example.com",
            scheme: "https",
            agentName: "main",
            workspaceName: "coder-dev-jordan",
            ownerName: "jordan"
        )
        return AnyView(HarnessConversation(model: model))
    }

    private static let answer = """
    The app is up at http://localhost:5173/app?tab=chats and the API answers on \
    [the health check](http://127.0.0.1:8080/healthz#status). The TLS proxy serves https://localhost/docs, \
    and the guide is still at https://coder.com/docs.

    ![Preview](http://0.0.0.0:5173/preview.png)
    """
}
#endif
