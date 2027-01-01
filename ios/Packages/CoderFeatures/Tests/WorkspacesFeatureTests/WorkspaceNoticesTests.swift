import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import WorkspacesFeature

@Suite("Workspace notices")
struct WorkspaceNoticesTests {
    let latest = TemplateVersion(id: "v2", name: "v2", message: "Adds **Node 22**.")

    func notices(
        _ workspace: Workspace,
        template: Template = Template(id: "t", organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "v2"),
        latestVersion: TemplateVersion? = nil,
        resolveAutostart: ResolveAutostartResponse? = nil,
        canUpdate: Bool = true,
        advanced: Bool = false,
        pending: Bool = false,
        now: Date = referenceNow
    ) -> [WorkspaceNotice] {
        WorkspaceNotices.notices(
            workspace: workspace, template: template, latestVersion: latestVersion, resolveAutostart: resolveAutostart,
            canUpdateWorkspace: canUpdate, advancedScheduling: advanced, showsPending: pending, now: now,
            locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!
        )
    }

    func outdated(_ overrides: (inout Workspace) -> Void = { _ in }) throws -> Workspace {
        try Fixture.workspace {
            $0.outdated = true
            overrides(&$0)
        }
    }

    /// A running workspace whose only agent fails with `lifecycle`.
    func unhealthy(lifecycle: WorkspaceAgentLifecycle, troubleshooting: String = "") throws -> Workspace {
        try Fixture.workspace {
            let agentID = $0.latestBuild.agents[0].id
            $0.health = try! decodeJSON(WorkspaceHealth.self, ["healthy": false, "failing_agents": [agentID]])
            for r in $0.latestBuild.resources.indices {
                for a in ($0.latestBuild.resources[r].agents ?? []).indices {
                    $0.latestBuild.resources[r].agents?[a].lifecycleState = lifecycle
                    $0.latestBuild.resources[r].agents?[a].troubleshootingURL = troubleshooting
                }
            }
        }
    }

    @Test("An outdated workspace shows the update as info with the version's Markdown message and Update")
    func updateAvailableIsInfoWithMessage() throws {
        let result = notices(try outdated(), latestVersion: latest)
        let notice = try #require(result.first)
        #expect(result.count == 1)
        #expect(notice.kind == .updateAvailable)
        #expect(notice.severity == .info)
        #expect(notice.title == "An update is available for your workspace")
        #expect(notice.detail == .markdown("Adds **Node 22**."))
        #expect(notice.actions == [.update])
    }

    @Test("Autostart is disabled only when an update is required, autostart is set and the parameters mismatch")
    func autostartDisabledWhenRequiredScheduledAndMismatched() throws {
        let required = try outdated {
            $0.automaticUpdates = .always
            $0.autostartSchedule = "CRON_TZ=UTC 30 9 * * 1-5"
        }
        #expect(WorkspaceNotices.needsResolveAutostart(required))
        let mismatch = ResolveAutostartResponse(parameterMismatch: true)
        let disabled = try #require(notices(required, latestVersion: latest, resolveAutostart: mismatch).first)
        #expect(disabled.kind == .autostartDisabled)
        #expect(disabled.severity == .warning)
        #expect(disabled.actions == [.update])

        #expect(notices(required, latestVersion: latest, resolveAutostart: ResolveAutostartResponse(parameterMismatch: false)).first?.kind == .updateAvailable)
        var unscheduled = required
        unscheduled.autostartSchedule = nil
        #expect(!WorkspaceNotices.needsResolveAutostart(unscheduled))
        #expect(notices(unscheduled, latestVersion: latest, resolveAutostart: mismatch).first?.kind == .updateAvailable)
        var notRequired = required
        notRequired.automaticUpdates = .never
        #expect(!WorkspaceNotices.needsResolveAutostart(notRequired))
        #expect(notices(notRequired, latestVersion: latest, resolveAutostart: mismatch).first?.kind == .updateAvailable)
    }

    @Test("Without the active version read yet there is no update notice")
    func noUpdateNoticeWithoutLatestVersion() throws {
        #expect(notices(try outdated()).isEmpty)
        #expect(notices(try Fixture.workspace(), latestVersion: latest).isEmpty)
    }

    @Test("Unhealthy agents show only while the workspace runs")
    func unhealthyOnlyWhileRunning() throws {
        let running = try unhealthy(lifecycle: .ready)
        #expect(notices(running).map(\.kind) == [.agentsNeedAttention])
        var stopped = running
        stopped.latestBuild.status = .stopped
        #expect(notices(stopped).isEmpty)
    }

    @Test("A failed startup script offers no Restart")
    func startupScriptFailureOmitsRestart() throws {
        let notice = try #require(notices(try unhealthy(lifecycle: .startError)).first)
        #expect(notice.kind == .startupScriptFailed)
        #expect(notice.title == "A startup script has failed")
        #expect(notice.actions.isEmpty)
    }

    @Test("Agents that need attention offer Restart only with updateWorkspace")
    func agentsNeedAttentionRestartNeedsUpdatePermission() throws {
        let workspace = try unhealthy(lifecycle: .ready)
        let notice = try #require(notices(workspace).first)
        #expect(notice.detail == .text("Open an agent's startup logs to view its health details."))
        #expect(notice.actions == [.restart])
        #expect(notices(workspace, canUpdate: false).first?.actions == [])
    }

    @Test("A troubleshooting address that is not a web link gets no button")
    func troubleshootingNeedsAWebLink() throws {
        let workspace = try unhealthy(lifecycle: .startError, troubleshooting: "ssh://dev")
        #expect(notices(workspace).first?.actions == [])
    }

    @Test("Troubleshooting opens the first agent's troubleshooting URL")
    func troubleshootingUsesFirstAgentURL() throws {
        let workspace = try unhealthy(lifecycle: .startError, troubleshooting: "https://coder.com/docs/troubleshooting")
        #expect(notices(workspace).first?.actions == [.troubleshooting(URL(string: "https://coder.com/docs/troubleshooting")!)])
        #expect(notices(try unhealthy(lifecycle: .ready, troubleshooting: "https://example.com/help")).first?.actions == [
            .restart, .troubleshooting(URL(string: "https://example.com/help")!),
        ])
    }

    @Test("The dormant notice needs advanced template scheduling")
    func dormantNeedsEntitlement() throws {
        let dormant = try Fixture.workspace { $0.dormantAt = Timestamp(date: referenceNow.addingTimeInterval(-86400)) }
        #expect(notices(dormant).isEmpty)
        let notice = try #require(notices(dormant, advanced: true).first)
        #expect(notice.kind == .dormant)
        #expect(notice.severity == .warning)
        #expect(notice.actions == [.activate])
    }

    @Test("The dormant detail names the unused time, the dormant day, and the deletion time when set")
    func dormantDetailWithAndWithoutDeletion() throws {
        let dormant = try Fixture.workspace {
            $0.lastUsedAt = Timestamp(date: referenceNow.addingTimeInterval(-10 * 86400))
            $0.dormantAt = Timestamp(date: Date(timeIntervalSince1970: 1_794_000_000))
        }
        let detail = try #require(notices(dormant, advanced: true).first?.detail)
        #expect(detail == .text(
            "This workspace has not been used for 10 days and was marked dormant on November 6, 2026. It is not scheduled for auto-deletion but will become a candidate if auto-deletion is enabled on this template. To keep it you must activate the workspace."
        ))
        var deleting = dormant
        deleting.deletingAt = Timestamp(date: Date(timeIntervalSince1970: 1_796_000_000))
        let deletingDetail = try #require(notices(deleting, advanced: true).first?.detail)
        guard case .text(let text) = deletingDetail else { Issue.record("not text"); return }
        #expect(text.contains("It is scheduled to be deleted on November 30, 2026 at"))
    }

    @Test("A queued build's notice shows five seconds after the build was created")
    func pendingAfterFiveSecondsWithQueue() throws {
        let created = referenceNow
        let queued = try Fixture.workspace {
            $0.latestBuild.status = .pending
            $0.latestBuild.createdAt = Timestamp(date: created)
            $0.latestBuild.job.queuePosition = 2
            $0.latestBuild.job.queueSize = 3
        }
        #expect(WorkspaceNotices.pendingRemaining(queued, now: created.addingTimeInterval(1)) == 4)
        #expect(WorkspaceNotices.pendingRemaining(queued, now: created.addingTimeInterval(5)) == 0)
        let notice = try #require(notices(queued, pending: true).first)
        #expect(notice.kind == .pending)
        #expect(notice.severity == .info)
        #expect(notice.footnote == "Position in queue: 2")
    }

    @Test("No pending notice without a queue or once the build left pending")
    func pendingHiddenWithEmptyQueueOrNotPending() throws {
        let emptyQueue = try Fixture.workspace {
            $0.latestBuild.status = .pending
            $0.latestBuild.job.queueSize = 0
        }
        #expect(WorkspaceNotices.pendingRemaining(emptyQueue, now: referenceNow) == nil)
        var starting = emptyQueue
        starting.latestBuild.status = .starting
        starting.latestBuild.job.queueSize = 2
        #expect(WorkspaceNotices.pendingRemaining(starting, now: referenceNow) == nil)
    }

    @Test("A deprecated template warns with its Markdown message")
    func deprecatedTemplateWarns() throws {
        let template = Template(
            id: "t", organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "v2",
            deprecated: true, deprecationMessage: "Use **docker-v2**."
        )
        let notice = try #require(notices(try Fixture.workspace(), template: template).first)
        #expect(notice.kind == .deprecated)
        #expect(notice.severity == .warning)
        #expect(notice.detail == .markdown("Use **docker-v2**."))
        let bare = Template(id: "t", organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "v2", deprecated: true)
        #expect(notices(try Fixture.workspace(), template: bare).first?.detail == nil)
    }

    @Test("Warnings come before info, each in the web's order")
    func warningsBeforeInfo() throws {
        var workspace = try unhealthy(lifecycle: .ready)
        workspace.outdated = true
        workspace.dormantAt = Timestamp(date: referenceNow)
        let template = Template(id: "t", organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "v2", deprecated: true)
        #expect(notices(workspace, template: template, latestVersion: latest, advanced: true).map(\.kind) == [
            .agentsNeedAttention, .dormant, .deprecated, .updateAvailable,
        ])
    }
}
