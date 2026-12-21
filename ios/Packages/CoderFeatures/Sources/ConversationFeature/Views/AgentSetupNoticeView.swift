import CoderModels
import DesignKit
import SwiftUI

/// `AgentSetupNotice` (`AP/components/AgentSetupNotice.tsx:52-180`): a
/// tertiary panel tucked behind the top of the composer. Its links open the
/// deployment's settings pages in the browser.
struct AgentSetupNoticeView: View {
    let notice: AgentSetupNotice
    let setup: AgentSetupModel
    /// The chat's organization, for the models page's `org` parameter.
    let organizationName: String?
    /// How far the composer overlaps the panel's bottom.
    var overlap: CGFloat = 0

    var body: some View {
        Text(message)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentPrimary)
            .tint(CoderColor.contentLink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10 + overlap)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(CoderColor.surfaceTertiary))
    }

    private var message: AttributedString {
        let markdown: String
        switch notice {
        case .aiGatewayDisabled:
            markdown = L10n.string("setup.aiGatewayDisabled")
        case .unsupportedProviders(let names, let isAdmin):
            let list = escaped(formatProviderList(names))
            let key = (isAdmin ? "setup.unsupported.admin" : "setup.unsupported") + (names.count == 1 ? ".one" : ".many")
            markdown = isAdmin
                ? L10n.format(key, list, Self.docsURL, link("ai/settings/providers"))
                : L10n.format(key, list, Self.docsURL)
        case .modelsUnavailable:
            markdown = L10n.string("setup.modelsUnavailable")
        case .setUpProvider(let needsModel):
            markdown = needsModel
                ? L10n.format("setup.providerAndModel", link("ai/settings/providers"), modelsLink)
                : L10n.format("setup.provider", link("ai/settings/providers"))
        case .setUpModel:
            markdown = L10n.format("setup.model", modelsLink)
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }

    /// The web links `docs("/coder-agents/models#providers")`, which is a
    /// 404 on the published docs, with or without a version segment; the
    /// page lives at `ai-coder/agents/models` there.
    private static let docsURL = "https://coder.com/docs/ai-coder/agents/models#providers"

    /// `organizationModelsPath`, or `/ai/settings/models` without an
    /// organization.
    private var modelsLink: String {
        link("ai/settings/models", query: organizationName.map { [URLQueryItem(name: "org", value: $0)] } ?? [])
    }

    private func link(_ path: String, query: [URLQueryItem] = []) -> String {
        setup.webURL(path, query: query)?.absoluteString ?? ""
    }

    /// Provider names are plain text inside the Markdown sentence.
    private func escaped(_ text: String) -> String {
        var result = ""
        for character in text {
            if "\\`*_[]<>#".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }
}
