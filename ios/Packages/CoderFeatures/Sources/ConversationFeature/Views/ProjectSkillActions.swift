import CoderModels
import DesignKit
import SwiftUI

/// `ProjectSkillActions`: a project's action skills above a composer, the
/// first three as buttons and the rest under More. Renders nothing without
/// actions.
struct ProjectSkillActions: View {
    let actions: [SkillMetadata]
    let onInvoke: (String) -> Void

    var body: some View {
        if !actions.isEmpty {
            AttachmentFlowLayout(spacing: 6) {
                ForEach(actions.prefix(maxInlineProjectActions), id: \.id) { skill in
                    Button { onInvoke(skill.name) } label: {
                        ActionPill { Text(skill.actionLabel).lineLimit(1) }
                    }
                    .buttonStyle(.plain)
                    // The web's tooltip: the full label, the command behind
                    // a display name, and the description.
                    .help(Self.details(skill, includingLabel: true))
                    .accessibilityHint(Self.details(skill, includingLabel: false))
                }
                if actions.count > maxInlineProjectActions {
                    moreMenu(Array(actions.dropFirst(maxInlineProjectActions)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.string("composer.projectActions"))
        }
    }

    private func moreMenu(_ skills: [SkillMetadata]) -> some View {
        Menu {
            ForEach(skills, id: \.id) { skill in
                Button { onInvoke(skill.name) } label: {
                    Text(skill.actionLabel)
                    let details = Self.details(skill, includingLabel: false)
                    if !details.isEmpty { Text(details) }
                }
            }
        } label: {
            ActionPill {
                HStack(spacing: 4) {
                    Text(L10n.string("composer.projectActions.more"))
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                }
            }
        }
        // Keeps the web's order when the menu opens upward.
        .menuOrder(.fixed)
        .accessibilityLabel(L10n.string("composer.projectActions.more.a11y"))
    }

    /// `SkillActionCommand` and the description, one per line.
    private static func details(_ skill: SkillMetadata, includingLabel: Bool) -> String {
        var lines = includingLabel ? [skill.actionLabel] : []
        if !skill.displayName.isEmpty { lines.append(L10n.format("composer.projectActions.command", skill.name)) }
        if !skill.description.isEmpty { lines.append(skill.description) }
        return lines.joined(separator: "\n")
    }
}

/// The web's small `outline` button, in the new chat chips' shape.
private struct ActionPill<Label: View>: View {
    @ViewBuilder let label: Label

    var body: some View {
        label
            .font(.custom(CoderFonts.Face.uiMedium.name, size: 15, relativeTo: .body))
            .foregroundStyle(CoderColor.contentPrimary)
            .padding(.horizontal, 14)
            .frame(minHeight: CoderMetrics.touchTarget)
            .background(Capsule().fill(CoderColor.surfaceSecondary))
            .overlay(Capsule().strokeBorder(CoderColor.border))
            .contentShape(Capsule())
    }
}

/// `refetchOnWindowFocus` of the actions: the app's focus is its return to
/// the foreground (docs/12 D3).
struct ProjectActionsForegroundRefetch: ViewModifier {
    let host: any SlashMenuHost
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) { old, new in
            if old == .background, new != .background, host.offersProjectActions { host.cache.refetchOnForeground() }
        }
    }
}
