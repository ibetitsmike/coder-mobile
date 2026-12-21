import CoderAPI
import CoderModels
import Foundation
import Observation
import QueryCache

/// The requests behind the composer's setup notice (docs/06 section 8.5).
public struct AgentSetupService: Sendable {
    /// `permissions.editDeploymentConfig`.
    public var canConfigure: @Sendable () async throws -> Bool
    /// `chatProviderConfigs`, fetched only for admins.
    public var aiProviders: @Sendable () async throws -> [AIProvider]
    /// Nil leaves the entitlements to whoever else observes them.
    public var entitlements: (@Sendable () async throws -> Entitlements)?
    /// The notice's links open the deployment's web pages.
    public var deploymentURL: URL?

    public init(
        canConfigure: @escaping @Sendable () async throws -> Bool,
        aiProviders: @escaping @Sendable () async throws -> [AIProvider],
        entitlements: (@Sendable () async throws -> Entitlements)?,
        deploymentURL: URL?
    ) {
        self.canConfigure = canConfigure
        self.aiProviders = aiProviders
        self.entitlements = entitlements
        self.deploymentURL = deploymentURL
    }

    /// A member: a notice only with no models.
    public static let member = AgentSetupService(
        canConfigure: { false }, aiProviders: { [] }, entitlements: nil, deploymentURL: nil
    )

    public static func live(client: APIClient) -> AgentSetupService {
        AgentSetupService(
            canConfigure: {
                let response = try await client.send(API.checkAuthorization(.agentSetup))
                return response[AuthorizationRequest.editDeploymentConfigKey] ?? false
            },
            aiProviders: { try await client.send(API.getAIProviders()) },
            entitlements: { try await client.getEntitlements() },
            deploymentURL: client.baseURL
        )
    }
}

/// Resolves `AgentSetupNotice` for a composer from the organization's model
/// catalog, the admin's provider list and the entitlements.
@MainActor
@Observable
public final class AgentSetupModel {
    @ObservationIgnored private let service: AgentSetupService
    @ObservationIgnored private let cache: QueryCache
    /// Nil until the permission check answers, so an admin never sees the
    /// member's notice first.
    public private(set) var isAdmin: Bool?

    public init(service: AgentSetupService, cache: QueryCache) {
        self.service = service
        self.cache = cache
    }

    /// Keeps the entitlements, and an admin's providers, observed while the
    /// composer shows.
    public func observe() async {
        let service = service
        if let entitlements = service.entitlements {
            cache.observe(QueryDefinition(key: .entitlements, fetch: entitlements))
        }
        defer { if service.entitlements != nil { cache.release(.entitlements) } }
        if isAdmin == nil {
            // The dashboard's permissions never fail the page; a failed
            // check counts as a member.
            isAdmin = (try? await service.canConfigure()) ?? false
        }
        let observesProviders = isAdmin == true
        if observesProviders {
            cache.observe(QueryDefinition(key: .aiProviders, fetch: service.aiProviders))
        }
        defer { if observesProviders { cache.release(.aiProviders) } }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// `aiGatewayDisabled`; also disables the composer.
    public var isAIGatewayDisabled: Bool {
        cache.data(.entitlements, as: Entitlements.self)?.isAIGatewayDisabled ?? false
    }

    /// `modelCount` is the option count, nil while the catalog loads.
    public func notice(catalog: OrganizationChatModelsResponse?, modelCount: Int?) -> AgentSetupNotice? {
        let gatewayDisabled = isAIGatewayDisabled
        guard let isAdmin else { return gatewayDisabled ? .aiGatewayDisabled : nil }
        let providers = cache.data(.aiProviders, as: [AIProvider].self)
        let providerCount = isAdmin && providers != nil && catalog != nil
            ? countConfiguredProviderConfigs(providers, catalog: catalog)
            : nil
        return AgentSetupNotice.resolve(
            isAdmin: isAdmin,
            providerCount: providerCount,
            modelCount: modelCount,
            unsupportedProviderNames: unsupportedProviderNames(catalog),
            aiGatewayDisabled: gatewayDisabled
        )
    }

    /// The deployment page a link opens (`/ai/settings/providers`).
    public func webURL(_ path: String, query: [URLQueryItem] = []) -> URL? {
        guard let base = service.deploymentURL else { return nil }
        var url = base.appending(path: path)
        if !query.isEmpty { url.append(queryItems: query) }
        return url
    }
}
