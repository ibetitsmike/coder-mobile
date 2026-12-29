import DesignKit
import SwiftUI

/// Screen 03 Deployment found (docs/10): confirm the deployment before
/// credentials are involved.
public struct DeploymentFoundView: View {
    let report: DeploymentCheckReport
    let isSigningIn: Bool
    let errorMessage: String?
    let onSignIn: () -> Void
    let onUseDifferent: () -> Void
    let onUseToken: () -> Void
    @Environment(\.onboardingBranded) private var branded
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(
        report: DeploymentCheckReport,
        isSigningIn: Bool,
        errorMessage: String? = nil,
        onSignIn: @escaping () -> Void,
        onUseDifferent: @escaping () -> Void,
        onUseToken: @escaping () -> Void
    ) {
        self.report = report
        self.isSigningIn = isSigningIn
        self.errorMessage = errorMessage
        self.onSignIn = onSignIn
        self.onUseDifferent = onUseDifferent
        self.onUseToken = onUseToken
    }

    public var body: some View {
        OnboardingListScaffold(step: 2) {
            Section {
                Text(L10n.string("found.title"))
                    .coderTextStyle(.title)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .plainListRow(top: CoderMetrics.space16)
                if branded {
                    // Screen 28 confirms the deployment with the filled URL
                    // field instead of the body text and deployment tile.
                    Text(L10n.string("url.field.label"))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .plainListRow(top: CoderMetrics.space24, bottom: CoderMetrics.space12)
                    urlField.plainListRow(bottom: CoderMetrics.space16)
                } else {
                    Text(L10n.string("found.body"))
                        .coderTextStyle(.body)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .plainListRow(top: CoderMetrics.space12, bottom: CoderMetrics.space24)
                }
            }

            Section {
                if !branded {
                    deploymentRow.surfaceListRow(minHeight: 76)
                }
                ForEach(report.rows) { row in
                    checkRow(row).surfaceListRow(minHeight: 48)
                }
            } footer: {
                if let errorMessage {
                    Label {
                        Text(verbatim: errorMessage)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.destructive)
                    .padding(.top, CoderMetrics.space8)
                    .onboardingSectionText()
                }
            }

            explanation.plainListRow(top: CoderMetrics.space16)
        } actions: {
            if branded {
                HStack(spacing: CoderMetrics.space12) {
                    useDifferentButton(L10n.string("found.change_deployment"))
                    signInButton
                }
            } else {
                signInButton
                useDifferentButton(L10n.string("found.use_different"))
            }
            UseTokenButton(action: onUseToken)
                .disabled(isSigningIn)
        }
    }

    private var signInButton: some View {
        Button {
            onSignIn()
        } label: {
            ActionLabel(title: L10n.string("found.sign_in"), isLoading: isSigningIn)
        }
        .primaryActionStyle()
        .disabled(isSigningIn || !report.canSignIn)
    }

    private func useDifferentButton(_ title: String) -> some View {
        Button {
            onUseDifferent()
        } label: {
            ActionLabel(title: title)
        }
        .outlineActionStyle(border: CoderColor.borderSecondary)
    }

    private var urlText: AttributedString {
        var scheme = AttributedString("\(report.address.scheme)://")
        scheme.foregroundColor = CoderColor.contentSecondary
        var host = AttributedString(report.address.displayHost.breakingAfterDots)
        host.foregroundColor = CoderColor.contentPrimary
        return scheme + host
    }

    /// The URL field from screen 02, filled and read only, with the check
    /// mark the design shows once the deployment answered.
    private var urlField: some View {
        HStack(spacing: CoderMetrics.space8) {
            Image(systemName: "globe")
                .foregroundStyle(CoderColor.contentSecondary)
                .accessibilityHidden(true)
            Group {
                // At accessibility sizes the URL wraps after its dots as one
                // text: two texts truncated each ("h…//", "co…om").
                if dynamicTypeSize.isAccessibilitySize {
                    Text(urlText)
                        .padding(.vertical, CoderMetrics.space8)
                } else {
                    HStack(spacing: 0) {
                        Text(verbatim: "\(report.address.scheme)://")
                            .foregroundStyle(CoderColor.contentSecondary)
                        Text(verbatim: report.address.displayHost)
                            .foregroundStyle(CoderColor.contentPrimary)
                    }
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
            }
            .coderTextStyle(.code, size: 15)
            Spacer(minLength: 0)
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(CoderColor.success)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, CoderMetrics.space16)
        .frame(minHeight: 56)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CoderColor.border))
        .padding(1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.string("url.field.label"))
        .accessibilityValue(Text(verbatim: report.address.baseURL.absoluteString))
    }

    private var deploymentRow: some View {
        HStack(spacing: CoderMetrics.space12) {
            IconTile(
                systemImage: "server.rack",
                tint: CoderColor.contentPrimary,
                fill: CoderColor.surfaceTertiary,
                size: 44
            )
            VStack(alignment: .leading, spacing: 2) {
                DotBreakingText(report.address.displayHost)
                    .coderTextStyle(.codeTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                if let meta {
                    SeparatedText(meta)
                        .coderTextStyle(.meta)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var meta: String? {
        guard let version = report.version else { return nil }
        return report.tlsVerified ? L10n.format("found.meta.tls", version) : L10n.format("found.meta", version)
    }

    /// At accessibility sizes the detail goes under the title: beside it,
    /// the title breaks inside a word ("reachab" over "le").
    private func checkRow(_ row: DeploymentCheckReport.Row) -> some View {
        HStack(spacing: CoderMetrics.space12) {
            rowGlyph(row.state)
                .frame(width: 20)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    rowTitleText(row)
                    detailText(row)
                }
                Spacer(minLength: 0)
            } else {
                rowTitleText(row)
                Spacer(minLength: 0)
                detailText(row)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func rowTitleText(_ row: DeploymentCheckReport.Row) -> some View {
        Text(rowTitle(row.kind))
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentPrimary)
    }

    @ViewBuilder
    private func detailText(_ row: DeploymentCheckReport.Row) -> some View {
        if let detail = detail(for: row) {
            SeparatedText(detail)
                .coderTextStyle(.meta)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }

    /// Without the deployment tile, its TLS and version metadata move onto
    /// the reachable and version rows (screen 28).
    private func detail(for row: DeploymentCheckReport.Row) -> String? {
        guard branded else { return row.detail }
        switch row.kind {
        case .reachable:
            guard let detail = row.detail, report.tlsVerified else { return row.detail }
            return L10n.format("found.row.reachable.tls", detail)
        case .versionSupported:
            return report.version.map { L10n.format("found.meta", $0) } ?? row.detail
        case .oauthEnabled:
            return row.detail
        }
    }

    @ViewBuilder
    private func rowGlyph(_ state: DeploymentCheckReport.RowState) -> some View {
        switch state {
        case .pending:
            ProgressView()
        case .passed:
            Image(systemName: "checkmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CoderColor.success)
        case .failed:
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CoderColor.destructive)
        }
    }

    private func rowTitle(_ kind: DeploymentCheckReport.Row.Kind) -> String {
        switch kind {
        case .reachable: L10n.string("found.row.reachable")
        case .versionSupported: L10n.string("found.row.version")
        case .oauthEnabled: L10n.string("found.row.oauth")
        }
    }

    private var explanation: some View {
        HStack(alignment: .top, spacing: CoderMetrics.space12) {
            if !branded {
                Image(systemName: "lock")
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
            Text(L10n.string("found.explanation"))
                .coderTextStyle(.callout)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}