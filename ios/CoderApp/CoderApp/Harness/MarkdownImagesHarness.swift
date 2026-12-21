#if DEBUG
import CoderModels
import ConversationFeature
import Foundation
import MarkdownKit
import QueryCache
import SwiftUI
import UIKit

/// An answer with every kind of Markdown image: external ones behind Load,
/// the deployment's own, a `data:` image, a blocked source, one without
/// alt text whose load fails, and images in a list, a quote and a table.
/// The images are drawn here, so nothing touches the network.
@MainActor
enum MarkdownImagesHarness {
    nonisolated static let screenIDs = ["Debug-MarkdownImages", "Debug-MarkdownImages-Loaded"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        let model = model()
        if id == "Debug-MarkdownImages-Loaded" {
            for source in externalSources { model.markdownImages?.consent(scope: "2", source: source) }
        }
        return AnyView(HarnessConversation(model: model, composer: { ConversationHarness.composer(for: $0) }))
    }

    private static let externalSources = [
        "https://diagrams.example.org/arch.png", "https://img.example.org/wide.png",
        "https://img.shields.io/badge/build-passing-green", "https://img.shields.io/badge/coverage-91-green",
        "https://cdn.example.net/chart.png", "https://quotes.example.org/q.png",
    ]

    private static var answer: String {
        let dot = drawn(width: 24, height: 24, color: .systemTeal).base64EncodedString()
        return """
        Here is the architecture diagram I drew:

        ![Architecture diagram](https://diagrams.example.org/arch.png)

        The deployment's logo loads directly: ![Coder logo](/icon/coder.png) and so does this \
        inline one ![dot](data:image/png;base64,\(dot)).

        A wide screenshot: ![Wide screenshot](https://img.example.org/wide.png)

        Badges: ![build](https://img.shields.io/badge/build-passing-green) ![coverage](https://img.shields.io/badge/coverage-91-green)

        This one is blocked: ![payload](javascript:alert(1))

        And one without alt text: ![](https://cdn.example.net/chart.png)

        - A list item with ![step](/icon/step.png)

        > A quote with ![quoted](https://quotes.example.org/q.png)

        | Name | Preview |
        | --- | --- |
        | Logo | ![logo](/icon/coder.png) |
        """
    }

    private static func model() -> ConversationModel {
        let now = Date()
        let chatID = String(format: "6f1c2a0e-0000-4000-8000-%012d", 14)
        let chat = AgentsHarness.chat(14, "Draw the architecture", status: "waiting", ago: 3, now: now, extra: [:])
        func entry(_ id: Int64, _ role: String, _ text: String) -> [String: Any] {
            ["id": id, "chat_id": chatID, "created_at": AgentsHarness.stamp(now), "role": role, "content": [["type": "text", "text": text]]]
        }
        let page = AgentsHarness.decode(ChatMessagesResponse.self, [
            "messages": [entry(2, "assistant", answer), entry(1, "user", "Sketch the system for me.")],
            "queued_messages": [], "has_more": false,
        ])
        let empty = AgentsHarness.decode(ChatMessagesResponse.self, ["messages": [], "queued_messages": [], "has_more": false])
        let service = ConversationService(
            getChat: { chat },
            fetchMessages: { beforeID, _, _ in beforeID == nil ? page : empty },
            streamEvents: { _, _ in AsyncStream { $0.yield(.open) } },
            deploymentURL: URL(string: "https://coder.example.com"),
            fetchImage: { request in
                let url: URL = switch request {
                case .deployment(let url), .external(let url): url
                }
                try await Task.sleep(for: .milliseconds(300))
                return try await image(for: url)
            }
        )
        return ConversationModel(chatID: chatID, service: service, cache: QueryCache(), registry: ChatStoreRegistry())
    }

    private static func image(for url: URL) throws -> Data {
        switch url.lastPathComponent {
        case "arch.png": drawn(width: 360, height: 220, color: .systemIndigo)
        case "wide.png": drawn(width: 1600, height: 400, color: .systemOrange)
        case "coder.png": drawn(width: 48, height: 48, color: .white)
        case "step.png": drawn(width: 32, height: 32, color: .systemGreen)
        case "q.png": drawn(width: 120, height: 60, color: .systemPink)
        case "build-passing-green", "coverage-91-green": drawn(width: 96, height: 20, color: .systemGreen)
        default: throw URLError(.badServerResponse)
        }
    }

    private static func drawn(width: CGFloat, height: CGFloat, color: UIColor) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.black.withAlphaComponent(0.25).setStroke()
            context.cgContext.setLineWidth(max(2, width / 100))
            context.cgContext.strokeEllipse(in: CGRect(x: width * 0.1, y: height * 0.1, width: width * 0.8, height: height * 0.8))
        }
    }
}
#endif
