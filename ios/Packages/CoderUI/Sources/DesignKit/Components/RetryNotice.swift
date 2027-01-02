import SwiftUI

/// What went wrong in place of a list or section, with a button to try again.
public struct RetryNotice: View {
    let title: String
    let detail: String?
    let retryTitle: String
    let onRetry: () -> Void

    public init(title: String, detail: String? = nil, retryTitle: String, onRetry: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.retryTitle = retryTitle
        self.onRetry = onRetry
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            Text(verbatim: title)
                .coderTextStyle(.rowTitle, size: 15)
                .foregroundStyle(CoderColor.contentPrimary)
            if let detail {
                Text(verbatim: detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            Button(retryTitle, action: onRetry)
                .secondaryActionStyle()
                .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
