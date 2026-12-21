import CoderModels
import Foundation

/// One of the web's workspace notifications (`WorkspaceNotifications.tsx:48-245`),
/// shown as a card on the detail screen (DECISIONS P26).
public struct WorkspaceNotice: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case updateAvailable, autostartDisabled, startupScriptFailed, agentsNeedAttention, dormant, pending, deprecated
    }

    public enum Severity: Sendable {
        case info, warning
    }

    public enum Detail: Equatable, Sendable {
        case text(String)
        case markdown(String)
    }

    public enum Action: Equatable, Sendable {
        case update, restart, activate
        case troubleshooting(URL)

        var command: WorkspaceCommand? {
            switch self {
            case .update: .update
            case .restart: .restart
            case .activate: .activate
            case .troubleshooting: nil
            }
        }
    }

    public var kind: Kind
    public var severity: Severity
    public var title: String
    public var detail: Detail?
    /// The pending notice's queue position, a line of its own on the web.
    public var footnote: String?
    public var actions: [Action]

    public var id: Kind { kind }
}

public enum WorkspaceNotices {
    /// The web shows the pending notice once the build has waited this long.
    public static let pendingDelay: TimeInterval = 5

    /// The notices for a workspace, warnings first (DECISIONS P26), each
    /// group in the web's order.
    public static func notices(
        workspace: Workspace,
        template: Template?,
        latestVersion: TemplateVersion?,
        resolveAutostart: ResolveAutostartResponse?,
        canUpdateWorkspace: Bool,
        advancedScheduling: Bool,
        showsPending: Bool,
        now: Date,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> [WorkspaceNotice] {
        var notices: [WorkspaceNotice] = []
        if workspace.outdated, let latestVersion {
            notices.append(update(workspace, latestVersion: latestVersion, resolveAutostart: resolveAutostart))
        }
        if workspace.latestBuild.status == .running, !workspace.health.healthy {
            notices.append(unhealthy(workspace, canUpdateWorkspace: canUpdateWorkspace))
        }
        if advancedScheduling, let dormantAt = workspace.dormantAt {
            notices.append(dormant(workspace, dormantAt: dormantAt.date, now: now, locale: locale, timeZone: timeZone))
        }
        if showsPending {
            notices.append(WorkspaceNotice(
                kind: .pending,
                severity: .info,
                title: L10n.string("notice.pending.title"),
                detail: .text(L10n.string("notice.pending.detail")),
                footnote: L10n.format("notice.pending.position", workspace.latestBuild.job.queuePosition),
                actions: []
            ))
        }
        if let template, template.deprecated {
            notices.append(WorkspaceNotice(
                kind: .deprecated,
                severity: .warning,
                title: L10n.string("notice.deprecated.title"),
                detail: template.deprecationMessage.isEmpty ? nil : .markdown(template.deprecationMessage),
                actions: []
            ))
        }
        return notices.filter { $0.severity == .warning } + notices.filter { $0.severity == .info }
    }

    /// `updateRequired`: only then can a parameter mismatch stop autostart,
    /// so only then is `resolve-autostart` read (DECISIONS P26).
    public static func needsResolveAutostart(_ workspace: Workspace) -> Bool {
        let updateRequired = (workspace.templateRequireActiveVersion || workspace.automaticUpdates == .always) && workspace.outdated
        return updateRequired && !(workspace.autostartSchedule ?? "").isEmpty
    }

    /// Whether the build waits in a provisioner queue. The notice shows
    /// `pendingDelay` after the build was created.
    public static func isQueued(_ workspace: Workspace) -> Bool {
        workspace.latestBuild.status == .pending && workspace.latestBuild.job.queueSize > 0
    }

    /// Seconds until a queued build's notice shows, zero or less once it
    /// shows; nil when the build is not queued.
    public static func pendingRemaining(_ workspace: Workspace, now: Date) -> TimeInterval? {
        guard isQueued(workspace) else { return nil }
        return pendingDelay - now.timeIntervalSince(workspace.latestBuild.createdAt.date)
    }

    private static func update(
        _ workspace: Workspace, latestVersion: TemplateVersion, resolveAutostart: ResolveAutostartResponse?
    ) -> WorkspaceNotice {
        let mismatch = resolveAutostart?.parameterMismatch ?? false
        if needsResolveAutostart(workspace), mismatch {
            return WorkspaceNotice(
                kind: .autostartDisabled,
                severity: .warning,
                title: L10n.string("notice.autostartDisabled.title"),
                detail: .text(L10n.string("notice.autostartDisabled.detail")),
                actions: [.update]
            )
        }
        return WorkspaceNotice(
            kind: .updateAvailable,
            severity: .info,
            title: L10n.string("notice.update.title"),
            detail: latestVersion.message.isEmpty ? nil : .markdown(latestVersion.message),
            actions: [.update]
        )
    }

    private static func unhealthy(_ workspace: Workspace, canUpdateWorkspace: Bool) -> WorkspaceNotice {
        let troubleshooting = troubleshootingURL(workspace).map { [WorkspaceNotice.Action.troubleshooting($0)] } ?? []
        if isStartupScriptFailure(workspace) {
            // Restarting does not fix a broken startup script.
            return WorkspaceNotice(
                kind: .startupScriptFailed,
                severity: .warning,
                title: L10n.string("notice.startupScript.title"),
                detail: .text(L10n.string("notice.startupScript.detail")),
                actions: troubleshooting
            )
        }
        return WorkspaceNotice(
            kind: .agentsNeedAttention,
            severity: .warning,
            title: L10n.string("notice.unhealthy.title"),
            detail: .text(L10n.string("notice.unhealthy.detail")),
            actions: (canUpdateWorkspace ? [.restart] : []) + troubleshooting
        )
    }

    private static func dormant(
        _ workspace: Workspace, dormantAt: Date, now: Date, locale: Locale, timeZone: TimeZone
    ) -> WorkspaceNotice {
        let unused = RelativeTime.humanize(seconds: max(0, now.timeIntervalSince(workspace.lastUsedAt.date)))
        let dayStyle = Date.FormatStyle(date: .long, time: .omitted, locale: locale, timeZone: timeZone)
        let marked = dormantAt.formatted(dayStyle)
        let detail = if let deletingAt = workspace.deletingAt {
            L10n.format(
                "notice.dormant.detailDeleting", unused, marked,
                deletingAt.date.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: locale, timeZone: timeZone))
            )
        } else {
            L10n.format("notice.dormant.detail", unused, marked)
        }
        return WorkspaceNotice(
            kind: .dormant,
            severity: .warning,
            title: L10n.string("notice.dormant.title"),
            detail: .text(detail),
            actions: [.activate]
        )
    }

    /// `findTroubleshootingURL`: the first agent's that has one.
    private static func troubleshootingURL(_ workspace: Workspace) -> URL? {
        workspace.latestBuild.resources
            .flatMap { $0.agents ?? [] }
            .first { !$0.troubleshootingURL.isEmpty }
            .flatMap { URL(string: $0.troubleshootingURL) }
    }

    /// `isStartupScriptFailure`: every failing agent's lifecycle is `start_error`.
    private static func isStartupScriptFailure(_ workspace: Workspace) -> Bool {
        let failing = Set(workspace.health.failingAgents)
        guard !failing.isEmpty else { return false }
        return workspace.latestBuild.resources
            .flatMap { $0.agents ?? [] }
            .allSatisfy { !failing.contains($0.id) || $0.lifecycleState == .startError }
    }
}
