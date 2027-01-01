import Foundation
import CoderModels

// Bootstrap endpoints: the calls the app makes before anything else renders.
// Builders mirror `site/src/api/api.ts` at the pinned commit.

extension API {
    /// `getBuildInfo` (`api.ts:1587-1590`), `GET /api/v2/buildinfo`.
    /// Unauthenticated: the login screen reads it before any token exists.
    public static func getBuildInfo() -> APIRequest<BuildInfoResponse> {
        APIRequest(method: .get, path: "/api/v2/buildinfo", requiresAuth: false)
    }

    /// `getAppearance` (`api.ts`), `GET /api/v2/appearance`.
    public static func getAppearance() -> APIRequest<AppearanceConfig> {
        APIRequest(method: .get, path: "/api/v2/appearance")
    }

    /// `getAuthenticatedUser` (`api.ts:522-523`), `GET /api/v2/users/me`.
    public static func getAuthenticatedUser() -> APIRequest<User> {
        APIRequest(method: .get, path: "/api/v2/users/me")
    }

    /// `getUsers` (`api.ts:619-630`), `GET /api/v2/users`.
    public static func getUsers(q: String, limit: Int) -> APIRequest<GetUsersResponse> {
        var params = SearchParams()
        params.add("q", q)
        params.add("limit", limit)
        return APIRequest(method: .get, path: "/api/v2/users", query: params.items)
    }

    /// `getUserAISpend` (`api.ts:527-532`), `GET /api/v2/users/me/ai/spend`.
    public static func getUserAISpend() -> APIRequest<UserAISpendStatus> {
        APIRequest(method: .get, path: "/api/v2/users/me/ai/spend")
    }

    /// `getUserOrganizationsAISpend` (`api.ts:549-556`),
    /// `GET /api/v2/users/me/ai/spend/organizations`.
    public static func getUserOrganizationsAISpend() -> APIRequest<UserOrganizationsAISpendStatus> {
        APIRequest(method: .get, path: "/api/v2/users/me/ai/spend/organizations")
    }

    /// `getOrganizations` (`api.ts:813-818`), `GET /api/v2/organizations`.
    public static func getOrganizations() -> APIRequest<[Organization]> {
        APIRequest(method: .get, path: "/api/v2/organizations")
    }

    /// `getExperiments` (`api.ts:1933-1937`), `GET /api/v2/experiments`.
    public static func getExperiments() -> APIRequest<[Experiment]> {
        APIRequest(method: .get, path: "/api/v2/experiments")
    }

    /// `getEntitlements` (`api.ts:1910-1927`), `GET /api/v2/entitlements`.
    /// Use `APIClient.getEntitlements()`, which keeps the web's 404 fallback.
    public static func getEntitlements() -> APIRequest<Entitlements> {
        APIRequest(method: .get, path: "/api/v2/entitlements")
    }

    /// `checkAuthorization` (`api.ts:566-575`), `POST /api/v2/authcheck`.
    public static func checkAuthorization(_ request: AuthorizationRequest) -> APIRequest<AuthorizationResponse> {
        APIRequest.json(.post, "/api/v2/authcheck", body: request)
    }
}
extension APIClient {
    /// `getEntitlements`: the route is enterprise only, so a 404 means no
    /// licence (`api.ts:1914-1924`).
    public func getEntitlements() async throws(APIError) -> Entitlements {
        do {
            return try await send(API.getEntitlements())
        } catch where error.status == 404 {
            return .unlicensed
        }
    }
}

extension AuthorizationRequest {
    /// The key of the Agents permission check in the response.
    public static let createChatKey = "createChat"

    /// The Agents check from `site/permissions.json:162-165` (docs/03 section 5.1).
    public static let createChat = AuthorizationRequest(checks: [
        createChatKey: AuthorizationCheck(
            object: AuthorizationObject(resourceType: .chat, ownerID: "me", anyOrg: true),
            action: .create
        ),
    ])

    /// The key of `editDeploymentConfig` in the response.
    public static let editDeploymentConfigKey = "editDeploymentConfig"

    /// `permissions.editDeploymentConfig`, which picks the admin variant of
    /// the composer's setup notice (`AgentChatPage.tsx:193-196, 879`).
    public static let agentSetup = AuthorizationRequest(checks: [
        editDeploymentConfigKey: AuthorizationCheck(
            object: AuthorizationObject(resourceType: .deploymentConfig),
            action: .update
        ),
    ])

    /// The key of the queue's check in the response.
    public static let updateChatKey = "canUpdateChat"

    /// `chatAuthorizationQuery` (`AP/components/ChatPageContent.tsx:398-412`),
    /// which gates deleting and sending queued messages.
    public static func updateChat(ownerID: String, organizationID: String) -> AuthorizationRequest {
        AuthorizationRequest(checks: [
            updateChatKey: AuthorizationCheck(
                object: AuthorizationObject(resourceType: .chat, ownerID: ownerID, organizationID: organizationID),
                action: .update
            ),
        ])
    }

    /// The key of `viewAllUsers` in the response.
    public static let viewAllUsersKey = "viewAllUsers"

    /// `permissions.viewAllUsers` (`site/permissions.json:2-5`), which the
    /// web's filters ask before they list users (`TemplatesFilter.tsx:41`).
    public static let viewAllUsers = AuthorizationRequest(checks: [
        viewAllUsersKey: AuthorizationCheck(object: AuthorizationObject(resourceType: .user), action: .read),
    ])

    /// The key of `viewAllLicenses` in the response.
    public static let viewAllLicensesKey = "viewAllLicenses"

    /// `permissions.viewAllLicenses` (`site/permissions.json:70-73`), which
    /// picks the admin action of `QueuedForCapacityCallout.tsx:44-69`.
    public static let viewAllLicenses = AuthorizationRequest(checks: [
        viewAllLicensesKey: AuthorizationCheck(
            object: AuthorizationObject(resourceType: .license),
            action: .read
        ),
    ])

    /// The keys of the five `*AnyChatModelConfig` checks.
    public static let chatModelConfigKeys = [
        "viewAnyChatModelConfig", "createAnyChatModelConfig", "editAnyChatModelConfig",
        "deleteAnyChatModelConfig", "shareAnyChatModelConfig",
    ]

    /// The checks behind the settings rows "Secrets (API keys)" and
    /// "Manage agents" (`site/permissions.json`, `modules/permissions/index.ts:18-45`).
    public static let agentSettings: AuthorizationRequest = {
        var checks = [
            editDeploymentConfigKey: AuthorizationCheck(
                object: AuthorizationObject(resourceType: .deploymentConfig),
                action: .update
            ),
        ]
        let actions: [RBACAction] = [.read, .create, .update, .delete, .share]
        for (key, action) in zip(chatModelConfigKeys, actions) {
            checks[key] = AuthorizationCheck(object: AuthorizationObject(resourceType: .chatModelConfig, anyOrg: true), action: action)
        }
        return AuthorizationRequest(checks: checks)
    }()

    /// The key of the share check in the response.
    public static let canShareChatKey = "canShareChat"

    /// The top bar's share check (`ChatTopBar.tsx:133-147`).
    public static func canShareChat(ownerID: String, organizationID: String) -> AuthorizationRequest {
        AuthorizationRequest(checks: [
            canShareChatKey: AuthorizationCheck(
                object: AuthorizationObject(resourceType: .chat, ownerID: ownerID, organizationID: organizationID),
                action: .share
            ),
        ])
    }

    public static let canReadFilesKey = "canReadFiles"

    public static func canReadFiles(workspaceID: String) -> AuthorizationRequest {
        AuthorizationRequest(checks: [
            canReadFilesKey: AuthorizationCheck(
                object: AuthorizationObject(resourceType: .workspace, resourceID: workspaceID),
                action: .ssh
            ),
        ])
    }
}
