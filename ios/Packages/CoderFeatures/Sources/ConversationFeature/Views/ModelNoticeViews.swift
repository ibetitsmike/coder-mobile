import DesignKit
import SwiftUI

/// Opens Settings at "Secrets (API keys)", the web's
/// `/agents/settings/api-keys`. The app injects it because Settings lives
/// in another module.
public struct OpenAPIKeysSettingsAction: Sendable {
    let open: @MainActor @Sendable () -> Void

    public init(_ open: @escaping @MainActor @Sendable () -> Void) {
        self.open = open
    }
}

extension EnvironmentValues {
    @Entry public var openAPIKeysSettings: OpenAPIKeysSettingsAction?
}

/// The unavailable model strip under the top bar
/// (`AgentChatPageView.tsx:627-637`): a polite live region, so VoiceOver
/// hears it when it appears or its text changes.
struct UnavailableModelStrip: View {
    let text: String

    var body: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 14))
                .foregroundStyle(CoderColor.borderWarning)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(CoderTextStyle.body.font(size: 12))
                .foregroundStyle(CoderColor.contentPrimary)
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CoderColor.surfaceOrange, ignoresSafeAreaEdges: [])
        .overlay(alignment: .bottom) { Rectangle().fill(CoderColor.borderWarning).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .onChange(of: text, initial: true) {
            AccessibilityNotification.Announcement(text).post()
        }
    }
}

/// "Configure your API keys in settings to enable models."
/// (`ModelSelectorHelp.tsx:25-35`), under the composer.
struct APIKeysHelpLine: View {
    @Environment(\.openAPIKeysSettings) private var openAPIKeysSettings

    /// Stands in for `/agents/settings/api-keys`; the tap opens Settings.
    private static let settingsLink = "coder-settings:api-keys"

    var body: some View {
        Text(message)
            .font(CoderTextStyle.body.font(size: 12))
            .foregroundStyle(CoderColor.contentSecondary)
            .tint(CoderColor.contentSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { _ in
                openAPIKeysSettings?.open()
                return .handled
            })
    }

    private var message: AttributedString {
        let markdown = L10n.format("model.apiKeysHelp", Self.settingsLink)
        var text = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        let links = text.runs.filter { $0.link != nil }.map(\.range)
        for range in links {
            text[range].underlineStyle = .single
            if openAPIKeysSettings == nil { text[range].link = nil }
        }
        return text
    }
}
