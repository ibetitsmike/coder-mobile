import CoderAPI
import CoderModels

public struct AutomationsService: Sendable {
    public var organizations: @Sendable () async throws -> [Organization]
    public var list: @Sendable (_ organizationID: String, AutomationFilter) async throws -> [Automation]
    public var authorize: @Sendable (AuthorizationRequest) async throws -> AuthorizationResponse

    public init(
        organizations: @escaping @Sendable () async throws -> [Organization],
        list: @escaping @Sendable (String, AutomationFilter) async throws -> [Automation],
        authorize: @escaping @Sendable (AuthorizationRequest) async throws -> AuthorizationResponse
    ) {
        self.organizations = organizations
        self.list = list
        self.authorize = authorize
    }
}
