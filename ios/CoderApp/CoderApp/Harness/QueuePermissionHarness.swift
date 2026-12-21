#if DEBUG
import CoderAPI
import ConversationFeature
import DesignKit
import SwiftUI

/// The sample conversation's queue when the `canUpdateChat` check fails or
/// denies (`ChatPageContent.tsx:398-416, 933-954`).
@MainActor
enum QueuePermissionHarness {
    nonisolated static let screenIDs = ["Debug-Queue-PermissionError", "Debug-Queue-NoPermission"]

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-Queue-PermissionError":
            // `httpapi.ResourceForbiddenResponse`, after a delay so Retry
            // shows its progress.
            let forbidden = APIError.http(
                status: 403,
                response: APIErrorResponse(
                    message: "Forbidden.",
                    detail: "You don't have permission to view this content. If you believe this is a mistake, please contact your administrator or try signing in with different credentials."
                ),
                body: nil
            )
            return AnyView(HarnessConversation(composer: {
                ConversationHarness.composer(for: $0, canUpdateChat: { _ in
                    try await Task.sleep(for: .seconds(2))
                    throw forbidden
                })
            }).environment(\.openWorkspaces, OpenWorkspacesAction {}))
        case "Debug-Queue-NoPermission":
            return AnyView(HarnessConversation(composer: { ConversationHarness.composer(for: $0, canUpdateChat: { _ in false }) }))
        default:
            return nil
        }
    }
}
#endif
