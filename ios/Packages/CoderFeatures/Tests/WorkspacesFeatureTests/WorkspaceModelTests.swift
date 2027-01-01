import CoderModels
import CoderTestSupport
import DesignKit
import Foundation
import Testing
@testable import WorkspacesFeature

@Suite("Workspace abilities")
struct WorkspaceAbilitiesTests {
    func abilities(isOwner: Bool = false, _ overrides: (inout Workspace) -> Void) throws -> WorkspaceAbilities {
        WorkspaceAbilities(try Fixture.workspace(overrides), canDebug: false, isOwner: isOwner)
    }

    @Test("A running workspace offers stop and restart, with update first when outdated")
    func running() throws {
        #expect(try abilities { $0.latestBuild.status = .running }.actions == [.stop, .restart])
        #expect(try abilities { $0.outdated = true }.actions == [.updateAndRestart, .stop, .restart])
        let required = try abilities {
            $0.outdated = true
            $0.templateRequireActiveVersion = true
        }
        #expect(required.actions == [.stop, .updateAndRestartRequireActiveVersion])
    }

    @Test("A stopped workspace with automatic updates only offers update and start")
    func stoppedAutomatic() throws {
        let result = try abilities {
            $0.latestBuild.status = .stopped
            $0.outdated = true
            $0.automaticUpdates = .always
        }
        #expect(result.actions == [.updateAndStart])
        #expect(try abilities { $0.latestBuild.status = .stopped }.actions == [.start])
    }

    @Test("A failed workspace offers retry, after update when outdated")
    func failed() throws {
        let result = try abilities {
            $0.latestBuild.status = .failed
            $0.outdated = true
        }
        #expect(result.actions == [.updateAndStart, .retry])
    }

    @Test("A failed transition that the app does not know cannot be repeated")
    func failedUnknownTransition() throws {
        let result = try abilities {
            $0.latestBuild.status = .failed
            $0.latestBuild.transition = .unknown("archive")
        }
        #expect(result.actions.isEmpty)
    }

    @Test("Dormancy wins over the build status")
    func dormant() throws {
        let result = try abilities {
            $0.latestBuild.status = .stopped
            $0.dormantAt = timestamp(referenceNow)
        }
        #expect(result.actions == [.activate])
    }

    @Test("Starting builds can be canceled by owners or when the template allows it")
    func cancel() throws {
        let starting: (inout Workspace) -> Void = {
            $0.latestBuild.status = .starting
            $0.templateAllowUserCancelWorkspaceJobs = false
        }
        #expect(try abilities(starting).canCancel == false)
        #expect(try abilities(isOwner: true, starting).canCancel == true)
        #expect(try abilities { $0.latestBuild.status = .pending }.canCancel == true)
        #expect(try abilities(starting).canAcceptJobs == false)
    }
}

@Suite("Workspace filter query")
struct WorkspaceFilterQueryTests {
    @Test("Chips keep first-seen order and free text follows them")
    func roundTrip() {
        let query = WorkspaceFilterQuery("status:running owner:me my box")
        #expect(query.chips.map(\.key) == ["status", "owner"])
        #expect(query.freeText == "my box")
        #expect(query.query == "status:running owner:me my box")
    }

    @Test("Unknown keys stay in the free text")
    func unknownKey() {
        let query = WorkspaceFilterQuery("owner:me name:foo")
        #expect(query.freeText == "name:foo")
        #expect(query.query == "owner:me name:foo")
    }

    @Test("Quoted values parse and re-quote")
    func quoted() {
        let query = WorkspaceFilterQuery("template:\"my template\"")
        #expect(query.value("template") == "my template")
        #expect(query.query == "template:\"my template\"")
    }

    @Test("Setting a status replaces the chip in place and nil removes it")
    func status() {
        var query = WorkspaceFilterQuery("owner:me status:running")
        query.status = .failed
        #expect(query.query == "owner:me status:failed")
        query.status = nil
        #expect(query.query == "owner:me")
    }

    @Test("Include shared swaps owner for user in place")
    func includeShared() {
        var query = WorkspaceFilterQuery("owner:me status:running")
        query.includeShared = true
        #expect(query.query == "user:me status:running")
        #expect(query.owner == "me")
        query.includeShared = false
        #expect(query.query == "owner:me status:running")
        query.owner = nil
        #expect(query.query == "status:running")
    }

    @Test("Attributes are exclusive")
    func attributes() {
        var query = WorkspaceFilterQuery("outdated:true")
        query.attribute = .dormant
        #expect(query.query == "dormant:true")
        query.attribute = nil
        #expect(query.query.isEmpty)
    }
}

@Suite("Workspace display")
struct WorkspaceDisplayTests {
    @Test("Running healthy workspaces show a success dot, unhealthy ones a warning")
    func health() throws {
        let healthy = WorkspaceStatusDisplay(try Fixture.workspace { $0.health.healthy = true })
        #expect(healthy == WorkspaceStatusDisplay(label: "Running", variant: .success, mark: .dot))
        let unhealthy = WorkspaceStatusDisplay(try Fixture.workspace { $0.health.healthy = false })
        #expect(unhealthy.variant == .warning)
        #expect(unhealthy.mark == .warning)
    }

    @Test("Pending builds show their queue position")
    func pending() throws {
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .pending
            $0.latestBuild.job.queuePosition = 3
            $0.latestBuild.job.queueSize = 5
        }
        #expect(WorkspaceStatusDisplay(workspace).label == "Position in queue: 3")
        var job = workspace.latestBuild.job
        job.queueSize = 0
        #expect(WorkspaceStatusDisplay(status: .pending, job: job).label == "Pending")
    }

    @Test("Last used reads Now within the hour, relative within a century, otherwise Never")
    func lastUsed() {
        #expect(lastUsedText(referenceNow.addingTimeInterval(-1800), now: referenceNow) == "Now")
        #expect(lastUsedText(referenceNow.addingTimeInterval(-3 * 3600), now: referenceNow) == "3 hours ago")
        #expect(lastUsedText(Date(timeIntervalSince1970: -7_000_000_000), now: referenceNow) == "Never")
    }

    @Test("Relative times follow the dayjs thresholds")
    func relative() {
        #expect(RelativeTime.humanize(seconds: 44) == "a few seconds")
        #expect(RelativeTime.humanize(seconds: 60) == "a minute")
        #expect(RelativeTime.humanize(seconds: 30 * 60) == "30 minutes")
        #expect(RelativeTime.humanize(seconds: 80 * 60) == "an hour")
        #expect(RelativeTime.humanize(seconds: 5 * 3600) == "5 hours")
        #expect(RelativeTime.humanize(seconds: 30 * 3600) == "a day")
        #expect(RelativeTime.humanize(seconds: 3 * 86_400) == "3 days")
        #expect(RelativeTime.fromNow(referenceNow.addingTimeInterval(7200), now: referenceNow) == "in 2 hours")
    }

    @Test("Dormant badges switch to deletion pending once a deletion date is set")
    func dormancy() throws {
        #expect(DormancyBadge(try Fixture.workspace()) == nil)
        let dormant = try Fixture.workspace { $0.dormantAt = timestamp(referenceNow) }
        #expect(DormancyBadge(dormant)?.label == "Dormant")
        let deleting = try Fixture.workspace {
            $0.dormantAt = timestamp(referenceNow)
            $0.deletingAt = timestamp(referenceNow.addingTimeInterval(86_400))
        }
        #expect(DormancyBadge(deleting)?.label == "Deletion pending")
    }

    @Test("The captured agent with finished scripts reads Ready")
    func agentReady() throws {
        let agent = try #require(Fixture.workspace().latestBuild.agents.first)
        #expect(AgentStatusDisplay(agent) == AgentStatusDisplay(label: "Ready", tone: .ready))
    }
}

@Suite("Workspace schedule")
struct WorkspaceScheduleTests {
    func running(deadlineIn: TimeInterval, maxDeadlineIn: TimeInterval? = nil) throws -> Workspace {
        try Fixture.workspace {
            $0.latestBuild.status = .running
            $0.latestBuild.transition = .start
            $0.latestBuild.job.status = .succeeded
            $0.latestBuild.deadline = timestamp(referenceNow.addingTimeInterval(deadlineIn))
            $0.latestBuild.maxDeadline = maxDeadlineIn.map { timestamp(referenceNow.addingTimeInterval($0)) }
            $0.latestBuild.updatedAt = timestamp(referenceNow)
        }
    }

    @Test("A near deadline is a danger, a far one is not")
    func deadline() throws {
        let soon = WorkspaceSchedule.autostop(try running(deadlineIn: 1800), activity: .inactive, now: referenceNow)
        #expect(soon.message == "Stop in 30 minutes")
        #expect(soon.danger)
        let later = WorkspaceSchedule.autostop(try running(deadlineIn: 3 * 3600), activity: .inactive, now: referenceNow)
        #expect(later.message == "Stop in 3 hours")
        #expect(!later.danger)
        let past = WorkspaceSchedule.autostop(try running(deadlineIn: -60), activity: .inactive, now: referenceNow)
        #expect(past.message == "Workspace is shutting down")
    }

    @Test("A connected workspace near its max deadline must stop soon")
    func requiredStop() throws {
        let workspace = try running(deadlineIn: 3600, maxDeadlineIn: 7200)
        let result = WorkspaceSchedule.autostop(workspace, activity: .connected, now: referenceNow)
        #expect(result == .init(message: "Required to stop soon", danger: true, kind: .requiredStopSoon))
    }

    @Test("Deadline reasons follow the shared contract")
    func deadlineReasonFollowsTheContract() throws {
        let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/deadline-change.json"))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try #require(object["cases"] as? [[String: Any]])
        #expect(!cases.isEmpty)
        let nowString = try #require(object["now"] as? String)
        let now = try #require(Timestamp(rfc3339: nowString)).date
        let template = try #require(object["template"] as? String)
        for item in cases {
            let name = try #require(item["name"] as? String)
            let changeObject = try #require(item["change"])
            let change = try decodeJSON(WorkspaceDeadlineChange.self, changeObject)
            let required = try #require(item["required_stop"] as? Bool)
            let expected = item["text"] as? String
            #expect(
                WorkspaceSchedule.deadlineReason(change, template: template, isRequiredStop: required, now: now) == expected,
                "\(name)"
            )
        }
    }

    @Test("A clock behind the change still says ago")
    func aClockThatIsBehindSaysAgo() throws {
        let object: [String: Any] = [
            "reason": "user_changed",
            "changed_at": timestamp(referenceNow.addingTimeInterval(30)).rawValue,
            "changed_by": ["username": "ada"],
            "sources": [],
        ]
        let change = try decodeJSON(WorkspaceDeadlineChange.self, object)
        let text = try #require(WorkspaceSchedule.deadlineReason(
            change, template: "Test Template", isRequiredStop: false, now: referenceNow
        ))
        #expect(text.hasSuffix("ago."))
    }

    @Test("A stopped workspace shows its TTL or Manual")
    func stopped() throws {
        let ttl = try Fixture.workspace {
            $0.latestBuild.transition = .stop
            $0.ttlMs = 8 * 3_600_000
        }
        #expect(WorkspaceSchedule.autostop(ttl, activity: .notRunning, now: referenceNow).message == "Stop 8 hours after start")
        let manual = try Fixture.workspace {
            $0.latestBuild.transition = .stop
            $0.ttlMs = nil
        }
        #expect(WorkspaceSchedule.autostop(manual, activity: .notRunning, now: referenceNow).message == "Manual")
    }

    @Test("One more hour fits only while a whole hour remains before the max deadline")
    func addHour() throws {
        let workspace = try running(deadlineIn: 2 * 3600)
        #expect(WorkspaceSchedule.canAddHour(deadline: referenceNow.addingTimeInterval(2 * 3600), workspace: workspace))
        #expect(!WorkspaceSchedule.canAddHour(deadline: referenceNow.addingTimeInterval(23.5 * 3600), workspace: workspace))
    }

    @Test("One hour less fits only while a whole hour remains after half an hour from now")
    func subtractHour() {
        #expect(WorkspaceSchedule.canSubtractHour(deadline: referenceNow.addingTimeInterval(1.5 * 3600), now: referenceNow))
        #expect(!WorkspaceSchedule.canSubtractHour(deadline: referenceNow.addingTimeInterval(1.4 * 3600), now: referenceNow))
    }

    @Test("Activity: no use since the build is ready, later use is connected, old use is inactive")
    func activity() throws {
        let ready = try Fixture.workspace {
            $0.latestBuild.status = .running
            $0.latestBuild.createdAt = timestamp(referenceNow.addingTimeInterval(-30))
            $0.lastUsedAt = timestamp(referenceNow.addingTimeInterval(-30))
            $0.health.healthy = true
        }
        #expect(WorkspaceActivityStatus(ready, now: referenceNow) == .ready)
        let connected = try Fixture.workspace {
            $0.latestBuild.status = .running
            $0.latestBuild.createdAt = timestamp(referenceNow.addingTimeInterval(-600))
            $0.lastUsedAt = timestamp(referenceNow.addingTimeInterval(-60))
        }
        #expect(WorkspaceActivityStatus(connected, now: referenceNow) == .connected)
        let inactive = try Fixture.workspace {
            $0.latestBuild.status = .running
            $0.lastUsedAt = timestamp(referenceNow.addingTimeInterval(-3600))
        }
        #expect(WorkspaceActivityStatus(inactive, now: referenceNow) == .inactive)
    }
}

@Suite("Workspace app links")
struct WorkspaceAppLinkTests {
    let deployment = URL(string: "https://coder.example.com")!

    func app(_ extra: [String: Any]) throws -> WorkspaceApp {
        var object: [String: Any] = [
            "id": "app-1", "external": false, "slug": "code server", "subdomain": false,
            "sharing_level": "owner", "health": "healthy", "hidden": false, "open_in": "tab", "statuses": [],
        ]
        object.merge(extra) { $1 }
        return try decodeJSON(WorkspaceApp.self, object)
    }

    func link(_ app: WorkspaceApp, region: Region? = nil) throws -> WorkspaceAppLink {
        let workspace = try Fixture.workspace()
        let agent = try #require(workspace.latestBuild.agents.first)
        return WorkspaceAppLink(app: app, workspace: workspace, agent: agent, deployment: deployment, region: region)
    }

    @Test("Path apps live under the deployment with an encoded slug")
    func path() throws {
        let result = try link(try app([:]))
        #expect(result == .url(URL(string: "https://coder.example.com/@jordan/maintainer.main/apps/code%20server/")!))
    }

    @Test("Subdomain apps use the region's wildcard host")
    func subdomain() throws {
        let region = Region(id: "r", name: "primary", displayName: "Primary", healthy: true,
                            pathAppURL: "https://coder.example.com", wildcardHostname: "*.apps.example.com")
        let result = try link(try app(["subdomain": true, "subdomain_name": "code--main--ws--jordan"]), region: region)
        #expect(result == .url(URL(string: "https://code--main--ws--jordan.apps.example.com/")!))
    }

    @Test("External apps open as is unless they want a session token outside HTTP")
    func external() throws {
        #expect(try link(try app(["external": true, "url": "https://example.com"])) == .url(URL(string: "https://example.com")!))
        #expect(try link(try app(["external": true, "url": "vscode://open?token=$SESSION_TOKEN"])) == .blocked)
    }

    @Test("An external app with another scheme does not open", arguments: [
        "zed://ssh/coder.dev", "coder://coder.example.com/v0/open/ws/dev/agent/main/rdp", "ssh://dev", "vnc://dev",
        "tel:+15550100", "coder-ios://agents?prompt=x", "javascript:alert(1)", "file:///etc/hosts", "https:", "docs",
    ])
    func externalSchemes(url: String) throws {
        #expect(try link(try app(["external": true, "url": url])) == .blocked)
    }

    @Test("Command apps open the terminal and hidden or unhealthy apps are not offered")
    func commandAndVisibility() throws {
        #expect(try link(try app(["command": "htop"])) == .terminal)
        var agent = try #require(Fixture.workspace().latestBuild.agents.first)
        agent.apps = [try app([:]), try app(["id": "h", "hidden": true]), try app(["id": "u", "health": "unhealthy"])]
        #expect(WorkspaceAppLink.visibleApps(agent).map(\.id) == ["app-1"])
    }
}

@Suite("Build logs and progress")
struct BuildLogTests {
    func log(_ id: Int64, _ stage: String, at seconds: TimeInterval, _ output: String = "line") throws -> ProvisionerJobLog {
        try decodeJSON(ProvisionerJobLog.self, [
            "id": id, "created_at": Timestamp(date: referenceNow.addingTimeInterval(seconds)).rawValue,
            "log_source": "provisioner", "log_level": "info", "stage": stage, "output": output,
        ])
    }

    @Test("Logs group by stage in arrival order with the last stage active while running")
    func stages() throws {
        let logs = [try log(1, "Setting up", at: 0), try log(2, "Setting up", at: 3.7), try log(3, "Planning", at: 4)]
        let stages = BuildLogStage.stages(logs, jobStatus: .running)
        #expect(stages.map(\.name) == ["Setting up", "Planning"])
        #expect(stages.map(\.state) == [.done, .active])
        #expect(stages[0].durationSeconds == 3)
        #expect(stages[1].durationSeconds == nil)
        #expect(BuildLogStage.stages(logs, jobStatus: .failed).last?.state == .failed)
    }

    @Test("Progress estimates against P50 and P95")
    func progress() throws {
        let template = Template(
            id: "t", organizationID: "o", organizationName: "coder", name: "coder-dev", activeVersionID: "v",
            buildTimeStats: ["start": TransitionStats(p50: 60_000, p95: 120_000)]
        )
        let workspace = try Fixture.workspace {
            $0.latestBuild.status = .starting
            $0.latestBuild.job.status = .running
            $0.latestBuild.job.startedAt = timestamp(referenceNow.addingTimeInterval(-30))
        }
        let progress = try #require(BuildProgress(workspace: workspace, template: template, now: referenceNow))
        #expect(progress.label == "Starting workspace...")
        #expect(progress.eta == "Up to 90 seconds remaining...")
        #expect(abs((progress.fraction ?? 0) - 0.5) < 0.001)
        let late = try #require(BuildProgress(workspace: workspace, template: template, now: referenceNow.addingTimeInterval(200)))
        #expect(late.eta == "Any moment now...")
        #expect(late.fraction == nil)
    }
}

@Suite("Agent metadata")
struct AgentMetadataTests {
    @Test("Percentages and ratios fill a meter, other values do not")
    func meter() {
        #expect(AgentMetadataItem.meter("34%") == 0.34)
        #expect(AgentMetadataItem.meter("4 / 16 GB") == 0.25)
        #expect(AgentMetadataItem.meter("5.1/16GiB").map { abs($0 - 5.1 / 16) < 0.0001 } == true)
        #expect(AgentMetadataItem.meter("linux") == nil)
    }
}
