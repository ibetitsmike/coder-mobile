import CoderModels
import DesignKit
import SwiftUI

/// The usage ring and its menu (`UsageMenu`, `UsageIndicator.tsx:153-181`).
/// Renders nothing while there is no section.
public struct UsageIndicatorButton: View {
    let model: UsageIndicatorModel
    let limit: Int
    @State private var showsMenu = false

    public init(model: UsageIndicatorModel, limit: Int = .max) {
        self.model = model
        self.limit = limit
    }

    public var body: some View {
#if DEBUG
        let _ = StreamPerfSpans.count("body.UsageButton")
#endif
        let sections = Array(model.sections.prefix(limit))
        if !sections.isEmpty {
            Button { showsMenu = true } label: {
                HStack(spacing: CoderMetrics.space12) {
                    ForEach(sections) { section in
                        UsageRing(section: section)
                            .help(section.hoverLabel)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // The rings never shrink, so a crowded top bar cannot squeeze them.
            .fixedSize()
            .accessibilityLabel(sections.ringsLabel)
            .accessibilityValue(sections.ringsValue)
            .popover(isPresented: $showsMenu) {
                UsageMenu(model: model)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }
}

/// `UsageRingProgress` (`UsageIndicator.tsx:224-259`): the section's
/// icon in the severity color on a top-bar glass circle, with the progress
/// on the circle's edge. The web's ring is 28 pt; here it takes the top
/// bar's one control size.
private struct UsageRing: View {
    let section: UsageSection

    var body: some View {
        ZStack {
            RingProgress(percent: section.percent, lineWidth: 2, color: section.severity.color)
                .padding(1)
            Image(systemName: section.icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(section.severity.color)
        }
        .frame(width: CoderMetrics.topBarControl, height: CoderMetrics.topBarControl)
        .glassEffect(.regular.interactive(), in: Circle())
    }
}

/// The menu's sections, separated by dividers (`UsageIndicator.tsx:171-178`).
/// With more than one organization the organization picker of the web user
/// menu leads (`UserDropdown.tsx:91-97`, DECISIONS P20), and a failed
/// refresh adds its warning under the spend.
public struct UsageMenu: View {
    let model: UsageIndicatorModel

    public init(model: UsageIndicatorModel) { self.model = model }

    @State private var showsOrganizations = false

    public var body: some View {
        let sections = model.sections
        VStack(alignment: .leading, spacing: 0) {
            if let selection = model.menuSpend?.organizationSelection {
                OrganizationMenuPicker(selection: selection, isExpanded: $showsOrganizations) {
                    model.selectedOrganizationID = $0
                }
                Divider().overlay(CoderColor.border)
            }
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 { Divider().overlay(CoderColor.border) }
                UsageSectionView(section: section)
                if section.id == "ai-spend", let warning = model.refreshError {
                    Text(verbatim: warning)
                        .coderTextStyle(.caption)
                        .foregroundStyle(CoderColor.contentSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, CoderMetrics.space8)
                        .padding(.bottom, CoderMetrics.space8)
                }
            }
        }
        .padding(CoderMetrics.space4)
        .frame(width: 240)
    }
}

/// `UserDropdownOrgSelect`: the shown organization, which expands an inline
/// list so the menu stays open while the user switches.
private struct OrganizationMenuPicker: View {
    let selection: UsageMenuSpend.OrganizationSelection
    @Binding var isExpanded: Bool
    let onSelect: (String) -> Void

    var body: some View {
        let shown = selection.shown.organization
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: CoderMetrics.space8) {
                    AvatarView(name: shown.title, picture: shown.icon, size: 20)
                    Text(verbatim: shown.title)
                        .coderTextStyle(.callout)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CoderColor.contentSecondary)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                }
                .padding(.horizontal, CoderMetrics.space8)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.format("usage.organization.label", shown.title))
            if isExpanded {
                ForEach(selection.organizations, id: \.organization.id) { entry in
                    row(entry, isSelected: entry.organization.id == shown.id)
                }
            }
        }
    }

    private func row(_ entry: UserOrganizationAISpend, isSelected: Bool) -> some View {
        let severity = entry.viewedSpend?.severity ?? .normal
        return Button {
            onSelect(entry.organization.id)
            withAnimation(.snappy(duration: 0.2)) { isExpanded = false }
        } label: {
            HStack(spacing: CoderMetrics.space8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CoderColor.contentPrimary)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 14)
                AvatarView(name: entry.organization.title, picture: entry.organization.icon, size: 20)
                Text(verbatim: entry.organization.title)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                SeverityBadge(severity: severity)
            }
            .padding(.horizontal, CoderMetrics.space8)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.organization.title, severity.label].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// `UsageSection` (`UsageIndicator.tsx:261-326`). The help tooltip becomes
/// an info button that reveals the text inline, as the context popover's
/// descriptions do.
private struct UsageSectionView: View {
    let section: UsageSection
    @State private var showsHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            if let help = section.help, showsHelp {
                Text(verbatim: help)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, CoderMetrics.space8)
                    .padding(.bottom, CoderMetrics.space8)
                    .accessibilityHidden(true)
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: CoderMetrics.space8) {
                Text(verbatim: section.title)
                    .coderTextStyle(.callout)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if section.showsProgress {
                    Text(verbatim: "\(Int(section.percent.rounded()))%")
                        .coderTextStyle(.caption)
                        .foregroundStyle(section.severity.color)
                }
            }
            .padding(.horizontal, CoderMetrics.space8)
            .padding(.vertical, 6)
            if section.showsProgress {
                UsageBar(percent: section.percent, color: section.severity.color)
                    .padding(.horizontal, CoderMetrics.space8)
                    .padding(.bottom, CoderMetrics.space8)
                    .accessibilityHidden(true)
            }
            HStack(alignment: .top, spacing: 6) {
                Text(detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let help = section.help {
                    helpButton(help)
                }
            }
            .padding(.horizontal, CoderMetrics.space8)
            .padding(.bottom, section.secondaryDetail == nil && section.notice == nil ? CoderMetrics.space8 : 6)
            if let notice = section.notice {
                Text(verbatim: notice)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, CoderMetrics.space8)
                    .padding(.bottom, section.secondaryDetail == nil ? CoderMetrics.space8 : 6)
            }
            if let secondary = section.secondaryDetail {
                Text(verbatim: secondary)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .padding(.horizontal, CoderMetrics.space8)
                    .padding(.bottom, CoderMetrics.space8)
            }
        }
        .accessibilityElement(children: section.help == nil ? .combine : .contain)
    }

    private func helpButton(_ help: String) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { showsHelp.toggle() }
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 13))
                .foregroundStyle(showsHelp ? CoderColor.contentPrimary : CoderColor.contentSecondary.opacity(0.7))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle().inset(by: -13))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(L10n.format("usage.helpLabel", section.title))
        .accessibilityValue(Text(verbatim: help))
        .accessibilityHint(L10n.string("usage.helpHint"))
    }

    /// The detail, then "(limit exceeded)" in destructive.
    private var detail: AttributedString {
        var text = AttributedString(section.detail)
        if section.isExceeded {
            var exceeded = AttributedString(" " + L10n.string("usage.aiSpend.exceeded"))
            exceeded.foregroundColor = CoderColor.destructive
            text += exceeded
        }
        return text
    }
}
