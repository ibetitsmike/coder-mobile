import CoderAPI
import CoderModels

enum TransferBlock: Equatable, Sendable {
    case agent
    case deployment
    case template

    static func find(
        host: FileHost,
        templateID: String,
        entitlements: @Sendable () async throws -> Entitlements,
        template: @Sendable (String) async throws -> Template
    ) async throws -> TransferBlock? {
        if host.isBlocked { return .agent }

        async let deployment: Bool = {
            do {
                let value = try await entitlements()
                return value.features["browser_only"]?.enabled == true
            } catch let error as APIError where error.status == 404 {
                return false
            }
        }()
        async let template: Bool = {
            do {
                let value = try await template(templateID)
                return value.browserOnly == true
            } catch let error as APIError where error.status == 403 || error.status == 404 {
                return false
            }
        }()

        let deploymentBlocked = try await deployment
        let templateBlocked = try await template
        if deploymentBlocked { return .deployment }
        if templateBlocked { return .template }
        return nil
    }
}
