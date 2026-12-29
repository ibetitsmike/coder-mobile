import CoderAPI
import CoderModels

public struct AutomationsService: Sendable {
    public var organizations: @Sendable () async throws -> [Organization]
    public var list: @Sendable (_ organizationID: String, AutomationFilter) async throws -> [Automation]
    public var authorize: @Sendable (AuthorizationRequest) async throws -> AuthorizationResponse
    public var automation: @Sendable (AutomationRef) async throws -> Automation
    public var modelName: @Sendable (_ organizationID: String, _ modelID: String) async throws -> String?
    public var projectName: @Sendable (_ projectID: String) async throws -> String?

    public init(
        organizations: @escaping @Sendable () async throws -> [Organization],
        list: @escaping @Sendable (String, AutomationFilter) async throws -> [Automation],
        authorize: @escaping @Sendable (AuthorizationRequest) async throws -> AuthorizationResponse,
        automation: @escaping @Sendable (AutomationRef) async throws -> Automation,
        modelName: @escaping @Sendable (String, String) async throws -> String?,
        projectName: @escaping @Sendable (String) async throws -> String?
    ) {
        self.organizations = organizations
        self.list = list
        self.authorize = authorize
        self.automation = automation
        self.modelName = modelName
        self.projectName = projectName
    }
}
