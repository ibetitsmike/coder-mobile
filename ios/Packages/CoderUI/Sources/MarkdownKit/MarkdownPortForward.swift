import CoderModels
import Observation
import SwiftUI

/// The workspace port that `localhost` links and images in a conversation's
/// prose lead to, as the web's `urlTransform` does
/// (`AgentChatPage.tsx:716-725`). A reference, so transcript cells that
/// rendered before the workspace loaded update when it does.
@MainActor
@Observable
public final class MarkdownPortForward {
    public var host: PortForwardHost?

    public init(host: PortForwardHost? = nil) {
        self.host = host
    }
}

extension EnvironmentValues {
    /// Nil for tool cards and their output, which keep `localhost` as the
    /// tool wrote it (`MessageBlocks.tsx:194-262` passes no `urlTransform`).
    @Entry public var markdownPortForward: MarkdownPortForward?
}
