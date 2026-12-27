#if DEBUG
import CoderModels
import DesignKit
import Foundation
import QueryCache
import SwiftUI
import WorkspacesFeature

/// The create workspace form with what the demo has none of: a required
/// sign-in, a connected and an optional one, and a preset value the
/// template rejects.
struct HarnessCreateWorkspace: View {
    @State private var templates: WorkspaceTemplatesModel
    private let template: Template?

    /// Without `opensForm` it stays on the template picker.
    init(opensForm: Bool) {
        let samples = [
            Template(
                id: "t1", organizationID: "o", organizationName: "coder", name: "coder-dogfood", displayName: "Coder on Coder",
                activeVersionID: "v1", description: "Everything needed to work on coder/coder.", activeUserCount: 184
            ),
            Template(
                id: "t2", organizationID: "o", organizationName: "coder", name: "kubernetes-legacy", displayName: "Kubernetes (legacy)",
                activeVersionID: "v1", deprecated: true, activeUserCount: 1
            ),
            Template(id: "t3", organizationID: "o", organizationName: "coder", name: "scratch", activeVersionID: "v1", activeUserCount: -1),
        ]
        var service = WorkspacesHarness.service(now: .now)
        service.templates = { samples }
        service.creatableOrganizations = { ids, _ in ids }
        service.template = { id in
            guard let match = samples.first(where: { $0.id == id }) else { throw URLError(.fileDoesNotExist) }
            return match
        }
        service.externalAuth = { _, _ in
            [
                TemplateVersionExternalAuth(id: "github", displayName: "GitHub", authenticateURL: "https://coder.example.com", authenticated: false),
                TemplateVersionExternalAuth(id: "artifactory", displayName: "JFrog Artifactory", authenticateURL: "https://coder.example.com", authenticated: true),
                TemplateVersionExternalAuth(id: "slack", displayName: "Slack", authenticateURL: "https://coder.example.com", authenticated: false, optional: true),
            ]
        }
        service.presets = { _ in
            [TemplateVersionPreset(id: "p", name: "Pittsburgh", parameters: [.init(name: "region", value: "us-pittsburgh")], isDefault: true)]
        }
        service.evaluateParameters = { _, _, values in
            let region = values.first { $0.name == "region" }?.value
            return DynamicParametersResponse(id: 0, parameters: [
                PreviewParameter(
                    name: "region", displayName: "Region", description: "Where the workspace runs.", ephemeral: false,
                    value: NullHCLString(value: region ?? "", valid: region != nil), mutable: false, order: 1, formType: "input",
                    diagnostics: [FriendlyDiagnostic(severity: .warning, summary: "This region closes in January", detail: "")]
                ),
            ])
        }
        _templates = State(initialValue: WorkspaceTemplatesModel(
            service: service, userID: "me", deploymentURL: URL(string: "https://coder.example.com")!, cache: QueryCache()
        ))
        template = opensForm ? samples[0] : nil
    }

    var body: some View {
        CoderColor.surfacePrimary.sheet(isPresented: .constant(true)) {
            CreateWorkspaceView(templates: templates, template: template) { _ in }
        }
    }
}
#endif
