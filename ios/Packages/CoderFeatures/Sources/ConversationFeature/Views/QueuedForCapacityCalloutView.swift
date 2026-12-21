import DesignKit
import SwiftUI

/// `QueuedForCapacityCallout` (`AP/components/ChatConversation/QueuedForCapacityCallout.tsx:71-78`):
/// a warning `Alert` under the transcript. Its links open in the browser
/// or the mail app.
struct QueuedForCapacityCalloutView: View {
    let notice: QueuedForCapacityNotice
    let deploymentURL: URL?

    var body: some View {
        CardIconStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space12) {
            Image(systemName: "exclamationmark.triangle")
                .font(CoderTextStyle.callout.font)
                .foregroundStyle(CoderColor.borderWarning)
                .accessibilityLabel(L10n.string("queued.warning"))
        } content: {
            Text(message)
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentPrimary)
                .tint(CoderColor.contentLink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(CoderMetrics.space16)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CoderColor.border))
    }

    private var message: AttributedString {
        let limit = switch notice.limit {
        case .community: L10n.string("queued.limit.community")
        case .license: L10n.string("queued.limit.license")
        // The web interpolates the number as is, without grouping.
        case .agentHours(let hours): L10n.format("queued.limit.agentHours", String(hours))
        }
        let action = switch notice.action {
        case .learnMore: L10n.format("queued.action.learnMore", Self.docsURL)
        case .contactSales: L10n.format("queued.action.contactSales", "mailto:sales@coder.com")
        case .startTrial: L10n.format("queued.action.startTrial", premiumURL, Self.docsURL)
        }
        let markdown = "\(limit) \(L10n.string("queued.message")) \(action)"
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }

    /// The web links `docs("/coder-agents/platform-controls#concurrent-agents")`,
    /// a 404 on the published docs; the page lives under `ai-coder/agents`.
    private static let docsURL = "https://coder.com/docs/ai-coder/agents/platform-controls#concurrent-agents"

    /// The web's `/deployment/premium` route, opened on the deployment.
    private var premiumURL: String {
        deploymentURL?.appending(path: "deployment/premium").absoluteString ?? ""
    }
}
