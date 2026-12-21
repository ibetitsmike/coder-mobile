import CoderAPI
import DesignKit
import SwiftUI

/// `ErrorAlert`: the failed queue check above the composer, with its Retry
/// (`AP/components/ChatPageContent.tsx:938-954`), and the model catalog
/// error under the top bar (`AgentChatPageView.tsx:624-626`).
struct ErrorAlertView: View {
    struct Retry {
        let isFetching: Bool
        let action: () -> Void
    }

    let content: ErrorAlertContent
    var retry: Retry?
    /// `ErrorAlertBox`'s `clampsDetail`, for the box under the top bar.
    var clampsDetail = false

    var body: some View {
        ErrorAlertBox(
            message: content.message, detail: content.detail, showsWorkspacesLink: content.showsWorkspacesLink, clampsDetail: clampsDetail
        ) {
            if let retry {
                Button(action: retry.action) {
                    HStack(spacing: 6) {
                        if retry.isFetching { ProgressView().controlSize(.small) }
                        Text(L10n.string("queue.permission.retry"))
                    }
                }
                .secondaryActionStyle(controlSize: .regular)
                .disabled(retry.isFetching)
                .padding(.top, 4)
            }
        }
    }
}
