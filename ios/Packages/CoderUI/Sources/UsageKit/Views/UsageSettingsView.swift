import CoderModels
import DesignKit
import SwiftUI

/// Settings > Account > Usage (DECISIONS P1): the AI spend as the web user
/// menu shows it (`UserDropdownAISpend.tsx`), with its organization picker
/// for users in more than one, and the workspace quota as the ring's menu
/// shows it. Read only.
public struct UsageSettingsView: View {
    let model: UsageIndicatorModel
    let username: String
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(model: UsageIndicatorModel, username: String) {
        self.model = model
        self.username = username
    }

    public var body: some View {
        let menu = model.menuSpend
        List {
            if let selection = menu?.organizationSelection {
                Section {
                    organizationPicker(selection)
                        .surfaceListRow(minHeight: 48)
                }
            }
            if let menu {
                Section {
                    spendRow(menu)
                        .surfaceListRow()
                } footer: {
                    if let warning = model.refreshError { footer(warning) }
                }
            }
            if let quota = model.quota {
                Section {
                    quotaRow(quota)
                        .surfaceListRow()
                } footer: {
                    if let help = quota.help { footer(help) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 0)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .navigationTitle(L10n.string("usage.title"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: username) { await model.observe(username: username) }
    }

    private func organizationPicker(_ selection: UsageMenuSpend.OrganizationSelection) -> some View {
        let entries = Dictionary(selection.organizations.map { ($0.organization.id, $0) }, uniquingKeysWith: { first, _ in first })
        let optionTitle = { (id: String) -> String in
            guard let entry = entries[id] else { return id }
            return (entry.viewedSpend?.severity ?? .normal).organizationLabel(entry.organization.title)
        }
        return Picker(
            selection: Binding(get: { selection.shown.organization.id }, set: { model.selectedOrganizationID = $0 })
        ) {
            ForEach(selection.organizations.map(\.organization.id), id: \.self) { id in
                Text(verbatim: optionTitle(id)).tag(id)
            }
        } label: {
            Text(L10n.string("usage.organization"))
                .coderTextStyle(.rowTitle, size: 15)
                .foregroundStyle(CoderColor.contentPrimary)
        }
        .pickerStyle(.menu)
    }

    private func spendRow(_ menu: UsageMenuSpend) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            header(
                L10n.string("usage.aiSpend.title"),
                trailing: menu.spend.flatMap { spend in
                    spend.spendLimit.map { limit in
                        usageProgressPercentage(used: Double(spend.currentSpend), budget: Double(limit))
                    }
                },
                severity: menu.spend?.severity ?? .normal
            )
            if let spend = menu.spend {
                amount(spend)
                if let limit = spend.spendLimit {
                    UsageBar(percent: usageProgressPercentage(used: Double(spend.currentSpend), budget: Double(limit)), color: spend.severity.color)
                        .accessibilityHidden(true)
                }
                if let notice = menu.pauseNotice {
                    caption(notice, color: CoderColor.contentPrimary)
                }
                caption(L10n.format("usage.settings.period", formatSpendPeriodLabel(start: menu.periodStart, end: menu.periodEnd)))
            } else {
                caption(L10n.string("usage.aiSpend.unavailable"))
            }
        }
        .padding(.vertical, CoderMetrics.space12)
        .accessibilityElement(children: .combine)
    }

    private func quotaRow(_ quota: UsageSection) -> some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            header(quota.title, trailing: quota.percent, severity: quota.severity)
            UsageBar(percent: quota.percent, color: quota.severity.color)
                .accessibilityHidden(true)
            caption(quota.detail)
        }
        .padding(.vertical, CoderMetrics.space12)
        .accessibilityElement(children: .combine)
    }

    /// The title, then "Limit exceeded" past the limit or else the percent.
    private func header(_ title: String, trailing percent: Double?, severity: UsageSeverity) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: CoderMetrics.space4))
            : AnyLayout(HStackLayout(spacing: CoderMetrics.space8))
        return layout {
            Text(verbatim: title)
                .coderTextStyle(.rowTitle, size: 15)
                .foregroundStyle(CoderColor.contentPrimary)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if severity == .exceeded {
                Label {
                    Text(L10n.string("usage.limitExceeded"))
                } icon: {
                    Image(systemName: "exclamationmark.octagon")
                }
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.destructive)
            } else if let percent {
                Text(verbatim: "\(Int(percent.rounded()))%")
                    .coderTextStyle(.caption)
                    .foregroundStyle(severity.color)
            }
        }
    }

    /// "$18 / $50 USD" or "$3 / Unlimited USD", the limit secondary.
    private func amount(_ spend: ViewedSpend) -> some View {
        var text = AttributedString(formatBudgetUSD(spend.currentSpend) + " ")
        text.foregroundColor = CoderColor.contentPrimary
        var limit = AttributedString(spend.spendLimit.map { L10n.format("usage.settings.limit", formatBudgetUSD($0)) } ?? L10n.string("usage.settings.limitUnlimited"))
        limit.foregroundColor = CoderColor.contentSecondary
        return Text(text + limit).coderTextStyle(.callout)
    }

    private func caption(_ text: String, color: Color = CoderColor.contentSecondary) -> some View {
        Text(verbatim: text)
            .coderTextStyle(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func footer(_ text: String) -> some View {
        Text(verbatim: text)
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.contentSecondary)
    }
}
