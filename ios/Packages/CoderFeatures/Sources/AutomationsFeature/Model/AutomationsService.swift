import CoderAPI
import CoderModels

public struct AutomationsService: Sendable {
    public var organizations: @Sendable () async throws -> [Organization]
    public var list: @Sendable (_ organizationID: String, AutomationFilter) async throws -> [Automation]
    public var authorize: @Sendable (AuthorizationRequest) async throws -> AuthorizationResponse
    public var automation: @Sendable (AutomationRef) async throws -> Automation
    public var setEnabled: @Sendable (AutomationRef, Bool) async throws -> Automation
    public var run: @Sendable (AutomationRef) async throws -> AutomationRun
    public var delete: @Sendable (AutomationRef) async throws -> Void
    public var create: @Sendable (_ organizationID: String, [String: JSONValue]) async throws -> Automation
    public var edit: @Sendable (AutomationRef, [String: JSONValue]) async throws -> Automation
    public var modelName: @Sendable (_ organizationID: String, _ modelID: String) async throws -> String?
    public var projectName: @Sendable (_ projectID: String) async throws -> String?

    public init(
        organizations: @escaping @Sendable () async throws -> [Organization],
        list: @escaping @Sendable (String, AutomationFilter) async throws -> [Automation],
        authorize: @escaping @Sendable (AuthorizationRequest) async throws -> AuthorizationResponse,
        automation: @escaping @Sendable (AutomationRef) async throws -> Automation,
        setEnabled: @escaping @Sendable (AutomationRef, Bool) async throws -> Automation,
        run: @escaping @Sendable (AutomationRef) async throws -> AutomationRun,
        delete: @escaping @Sendable (AutomationRef) async throws -> Void,
        create: @escaping @Sendable (String, [String: JSONValue]) async throws -> Automation,
        edit: @escaping @Sendable (AutomationRef, [String: JSONValue]) async throws -> Automation,
        modelName: @escaping @Sendable (String, String) async throws -> String?,
        projectName: @escaping @Sendable (String) async throws -> String?
    ) {
        self.organizations = organizations
        self.list = list
        self.authorize = authorize
        self.automation = automation
        self.setEnabled = setEnabled
        self.run = run
        self.delete = delete
        self.create = create
        self.edit = edit
        self.modelName = modelName
        self.projectName = projectName
    }

    public static func live(client: APIClient) -> AutomationsService {
        AutomationsService(
            organizations: { try await client.send(API.getOrganizations()) },
            list: { organizationID, filter in
                let response = try await client.send(API.getAutomations(organizationID: organizationID, filter: filter))
                return response.automations
            },
            authorize: { try await client.send(API.checkAuthorization($0)) },
            automation: { ref in
                try await client.send(API.getAutomation(organizationID: ref.organizationID, id: ref.id))
            },
            setEnabled: { ref, isEnabled in
                try await client.send(API.setAutomationEnabled(
                    organizationID: ref.organizationID, id: ref.id, isEnabled: isEnabled
                ))
            },
            run: { ref in
                try await client.send(API.runAutomation(organizationID: ref.organizationID, id: ref.id))
            },
            delete: { ref in
                _ = try await client.send(API.deleteAutomation(organizationID: ref.organizationID, id: ref.id))
            },
            create: { organizationID, body in
                try await client.send(API.createAutomation(organizationID: organizationID, body: body))
            },
            edit: { ref, body in
                try await client.send(API.editAutomation(organizationID: ref.organizationID, id: ref.id, body: body))
            },
            modelName: { organizationID, modelID in
                let response = try await client.send(API.getChatModels(organizationID: organizationID))
                guard let model = response.models.first(where: { $0.id == modelID }) else { return nil }
                return model.displayName.isEmpty ? model.model : model.displayName
            },
            projectName: { projectID in
                let projects = try await client.send(API.getChatProjects())
                return projects.first { $0.id == projectID }?.name
            }
        )
    }
}
