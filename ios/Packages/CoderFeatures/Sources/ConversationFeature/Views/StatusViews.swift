import CoderModels
import CoderRealtime
import DesignKit
import SwiftUI

/// The retry and reconnect callouts inside the live row and the failure row
/// (docs/07 section 2.10, `ChatStatusCallout.tsx`).
struct StatusCallout: View {
    enum Content {
        case retry(RetryState)
        case reconnect(ReconnectSchedule)
        case failure(ChatDetailError)
    }

    let content: Content
    /// Shown as a Retry button under the message.
    var onRetry: (() -> Void)?
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .font(.system(size: 15))
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                Text(message)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .textSelection(.enabled)
                if let detail {
                    detailView(detail)
                }
                metadata
                if let url = statusURL {
                    Button(L10n.string("callout.statusLink")) { openURL(url) }
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentLink)
                        .buttonStyle(.plain)
                }
                if let onRetry {
                    Button(L10n.string("conversation.loadRetry"), action: onRetry)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentLink)
                        .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.35)))
        .accessibilityElement(children: .combine)
    }

    /// Severity is info for a generic retry, warning otherwise
    /// (`ChatStatusCallout.tsx:64-69`).
    private var tint: Color {
        switch content {
        case .retry(let retry): retry.kind == .generic ? CoderColor.contentLink : CoderColor.warning
        case .reconnect: CoderColor.warning
        case .failure: CoderColor.destructive
        }
    }

    private var icon: String {
        switch content {
        case .retry: "arrow.clockwise"
        case .reconnect: "wifi.exclamationmark"
        case .failure: "exclamationmark.triangle"
        }
    }

    private var title: String {
        switch content {
        case .retry(let retry): errorTitle(retry.kind, mode: .retry)
        case .reconnect: L10n.string("conversation.reconnecting.title")
        case .failure(let error): errorTitle(error.kind, mode: .error)
        }
    }

    private var message: String {
        switch content {
        case .retry(let retry): retry.error.isEmpty ? L10n.string("conversation.retry.defaultBody") : retry.error
        case .reconnect: L10n.string("conversation.reconnecting.body")
        case .failure(let error): error.message
        }
    }

    private var detail: String? {
        if case .failure(let error) = content { return nonEmpty(error.detail) }
        return nil
    }

    @ViewBuilder
    private func detailView(_ detail: String) -> some View {
        if case .failure(let error) = content, error.kind == .generic {
            CodeBox(text: detail)
                .background(RoundedRectangle(cornerRadius: 8).fill(CoderColor.surfaceSecondary))
        } else {
            Text(detail)
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    private var statusURL: URL? {
        switch content {
        case .retry(let retry): providerStatusURL(kind: retry.kind, provider: retry.provider)
        case .failure(let error): providerStatusURL(kind: error.kind, provider: error.provider)
        case .reconnect: nil
        }
    }

    /// "Retrying in {s}s" counts down to the deadline every 100 ms and
    /// hides once it passes; "Attempt {n}" follows.
    @ViewBuilder
    private var metadata: some View {
        switch content {
        case .retry(let retry):
            MetadataLine(deadline: retry.retryingAt?.date, countdownKey: "callout.retryingIn", attempt: retry.attempt)
        case .reconnect(let schedule):
            MetadataLine(deadline: schedule.retryingAt, countdownKey: "callout.reconnectingIn", attempt: schedule.attempt)
        case .failure(let error):
            if let code = error.statusCode {
                Text(L10n.format("callout.httpStatus", code))
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
    }
}

private struct MetadataLine: View {
    let deadline: Date?
    let countdownKey: String
    let attempt: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            HStack(spacing: 12) {
                if let deadline, deadline > context.date {
                    let seconds = Int(deadline.timeIntervalSince(context.date).rounded(.up))
                    Text(L10n.format(countdownKey, seconds))
                }
                Text(L10n.format("callout.attempt", attempt))
            }
            .coderTextStyle(.meta)
            .foregroundStyle(CoderColor.contentSecondary)
            .monospacedDigit()
        }
    }
}
