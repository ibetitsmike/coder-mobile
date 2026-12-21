#if DEBUG
import CoderAPI
import CoderModels
import Foundation
import PortsFeature
import WorkspacesFeature

/// coder-dev-jordan in the states that raise the web's workspace
/// notifications (#12, DECISIONS P26), and its parameters (P33).
@MainActor
struct HarnessNotices {
    enum Fixture {
        case update, updateLong, autostartDisabled, unhealthy, startupScript, readOnly
        case dormant, dormantDelete, pending, deprecated, all
        /// The parameters screen with a template's worth of parameters.
        case parameters, parametersEmpty, parametersError, parametersLoading
    }

    var fixture: Fixture

    private var opensParameters: Bool {
        [.parameters, .parametersEmpty, .parametersError, .parametersLoading].contains(fixture)
    }

    func apply(to service: inout WorkspacesService) {
        let fixture = fixture
        let workspaceID = WorkspacesHarness.coderDevWorkspaceID
        let now = Date.now
        let edit: @Sendable (Workspace) -> Workspace = { value in
            guard value.id == workspaceID else { return value }
            return Self.edit(value, fixture: fixture, now: now)
        }
        let workspace = service.workspace
        let workspaces = service.workspaces
        service.workspace = { owner, name in edit(try await workspace(owner, name)) }
        service.workspaces = { q, limit, offset in
            var page = try await workspaces(q, limit, offset)
            page.workspaces = page.workspaces.map(edit)
            return page
        }
        let message = fixture == .updateLong ? Self.longMessage : "Node 22 base image and **faster** startup."
        service.templateVersion = { id in TemplateVersion(id: id, name: "v12", message: message) }
        service.resolveAutostart = { _ in ResolveAutostartResponse(parameterMismatch: fixture == .autostartDisabled) }
        let baseTemplate = service.template
        let deprecated = fixture == .deprecated || fixture == .all
        service.template = { id in
            var template = try await baseTemplate(id)
            if deprecated {
                template.deprecated = true
                template.deprecationMessage = "This template is retired. Move to **coder-dev-v2** before March 1."
            }
            return template
        }
        let canUpdate = fixture != .readOnly
        service.permissions = { _ in ["updateWorkspace": canUpdate, "readWorkspace": true] }
        service.ports.entitlements = {
            Entitlements(
                features: [FeatureName.advancedTemplateScheduling.rawValue: Feature(entitlement: .entitled, enabled: true)],
                hasLicense: true
            )
        }
        service.buildParameters = { _ in
            switch fixture {
            case .parametersLoading: try await Task.sleep(for: .seconds(3600))
            case .parametersError:
                throw APIError.http(
                    status: 500,
                    response: APIErrorResponse(
                        message: "Internal error fetching workspace build parameters.",
                        detail: "pq: canceling statement due to statement timeout"
                    ),
                    body: nil
                )
            default: try await Task.sleep(for: .milliseconds(300))
            }
            return fixture == .parametersEmpty ? [] : Self.values
        }
        service.evaluateParameters = { _, _, values in
            let inputs = Dictionary(values.map { ($0.name, $0.value) }) { _, later in later }
            return DynamicParametersResponse(id: 0, parameters: fixture == .parametersEmpty ? [] : Self.parameters.map { parameter in
                var parameter = parameter
                if let input = inputs[parameter.name] { parameter.value = NullHCLString(value: input, valid: true) }
                return parameter
            })
        }
    }

    func open(_ model: WorkspaceDetailModel) async {
        guard opensParameters else { return }
        for _ in 0..<50 where model.workspace == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(0.6))
        model.showParameters()
    }

    private nonisolated static func edit(_ value: Workspace, fixture: Fixture, now: Date) -> Workspace {
        var value = value
        let unhealthy: WorkspaceAgentLifecycle? = switch fixture {
        case .unhealthy, .readOnly, .all: .ready
        case .startupScript: .startError
        default: nil
        }
        switch fixture {
        case .update, .updateLong, .all:
            value.outdated = true
        case .autostartDisabled:
            value.outdated = true
            value.automaticUpdates = .always
            value.autostartSchedule = "CRON_TZ=America/New_York 30 8 * * 1-5"
        case .dormant, .dormantDelete:
            value.lastUsedAt = Timestamp(date: now.addingTimeInterval(-33 * 86400))
            value.dormantAt = Timestamp(date: now.addingTimeInterval(-3 * 86400))
            if fixture == .dormantDelete { value.deletingAt = Timestamp(date: now.addingTimeInterval(27 * 86400)) }
        case .pending:
            value.latestBuild.status = .pending
            value.latestBuild.job.status = .pending
            value.latestBuild.job.startedAt = nil
            value.latestBuild.job.completedAt = nil
            value.latestBuild.job.queuePosition = 3
            value.latestBuild.job.queueSize = 5
            value.latestBuild.createdAt = Timestamp(date: now.addingTimeInterval(-60))
        default:
            break
        }
        if fixture == .all {
            value.lastUsedAt = Timestamp(date: now.addingTimeInterval(-33 * 86400))
            value.dormantAt = Timestamp(date: now.addingTimeInterval(-3 * 86400))
        }
        if let unhealthy {
            var failing: [String] = []
            for r in value.latestBuild.resources.indices {
                for a in (value.latestBuild.resources[r].agents ?? []).indices {
                    value.latestBuild.resources[r].agents?[a].lifecycleState = unhealthy
                    value.latestBuild.resources[r].agents?[a].troubleshootingURL = "https://coder.com/docs/admin/templates/troubleshooting"
                    if let id = value.latestBuild.resources[r].agents?[a].id { failing.append(id) }
                }
            }
            let health = try? JSONSerialization.data(withJSONObject: ["healthy": false, "failing_agents": failing])
            if let health, let decoded = try? WireJSON.decoder.decode(WorkspaceHealth.self, from: health) { value.health = decoded }
        }
        return value
    }

    nonisolated static let longMessage = """
        ## What's new in v12

        - Node 22 base image, with **corepack** enabled
        - Go 1.25 and the latest `gopls`
        - The home volume moves to a faster storage class; the first start copies it over, which can take a few minutes

        Restart any running dev servers after the update. See the [changelog](https://github.com/coder/coder/releases) for details.
        """

    nonisolated static let values = [
        WorkspaceBuildParameter(name: "region", value: "eu-west"),
        WorkspaceBuildParameter(name: "instance_type", value: "c7i.2xlarge"),
        WorkspaceBuildParameter(name: "disk_size", value: "120"),
        WorkspaceBuildParameter(name: "dotfiles_uri", value: "https://github.com/jordan/dotfiles"),
        WorkspaceBuildParameter(name: "api_token", value: "ghp_redacted_example"),
        WorkspaceBuildParameter(name: "ides", value: "[\"code-server\",\"jetbrains\"]"),
        WorkspaceBuildParameter(name: "debug_logging", value: "false"),
    ]

    nonisolated static let parameters: [PreviewParameter] = {
        func value(_ string: String) -> NullHCLString { NullHCLString(value: string, valid: true) }
        func option(_ name: String, _ raw: String) -> PreviewParameterOption { PreviewParameterOption(name: name, value: value(raw)) }
        return [
            PreviewParameter(
                name: "region", displayName: "Region", description: "Where the workspace runs. Pick the one closest to you.",
                ephemeral: false, value: value("eu-west"),
                options: [option("US East", "us-east"), option("Europe West", "eu-west"), option("Asia Pacific", "ap-south")],
                mutable: false, required: true, order: 1, formType: "radio"
            ),
            PreviewParameter(
                name: "instance_type", displayName: "Instance type", ephemeral: false, value: value("c7i.2xlarge"),
                options: [option("8 vCPU, 16 GiB", "c7i.2xlarge"), option("16 vCPU, 32 GiB", "c7i.4xlarge")],
                order: 2, formType: "dropdown"
            ),
            PreviewParameter(
                name: "disk_size", displayName: "Home disk (GiB)", description: "The size of the persistent home volume.",
                ephemeral: false, value: value("120"), mutable: false, order: 3, formType: "slider"
            ),
            PreviewParameter(
                name: "dotfiles_uri", displayName: "Dotfiles repository", ephemeral: false,
                value: value("https://github.com/jordan/dotfiles"), order: 4, formType: "input"
            ),
            PreviewParameter(
                name: "api_token", displayName: "GitHub token", description: "Used to clone private repositories.",
                ephemeral: false, value: value("ghp_redacted_example"), required: true, order: 5, formType: "input",
                styling: PreviewParameterStyling(maskInput: true)
            ),
            PreviewParameter(
                name: "ides", displayName: "IDEs", ephemeral: false, value: value("[\"code-server\",\"jetbrains\"]"),
                options: [option("code-server", "code-server"), option("JetBrains Gateway", "jetbrains"), option("Cursor", "cursor")],
                order: 6, formType: "multi-select"
            ),
            PreviewParameter(
                name: "debug_logging", displayName: "Debug logging", description: "Verbose agent logs for this start only.",
                ephemeral: true, value: value("false"), order: 7, formType: "switch"
            ),
        ]
    }()
}
#endif
