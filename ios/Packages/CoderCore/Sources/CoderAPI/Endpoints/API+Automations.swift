import CoderModels
import Foundation

public struct AutomationFilter: Hashable, Sendable {
    public var search = ""
    public var isEnabled: Bool?
    public var isMine = false

    public init(search: String = "", isEnabled: Bool? = nil, isMine: Bool = false) {
        self.search = search
        self.isEnabled = isEnabled
        self.isMine = isMine
    }

    /// What the server filters by, `matchesChatAutomation` in coder/coder#33810. Servers before it
    /// return the whole list. A field that the answer lacks never hides a row.
    public func matches(_ automation: Automation) -> Bool {
        if let isEnabled, isEnabled != automation.isEnabled { return false }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty { return true }
        var fields: [String?] = [
            automation.name, automation.prompt, automation.ownerName, automation.ownerUsername,
        ]
        if automation.kind == .event {
            fields.append("mcp event")
            fields.append(automation.eventName)
        }
        if fields.compactMap({ $0 }).contains(where: { $0.lowercased().contains(query) }) {
            return true
        }
        return automation.ownerUsername == nil || (automation.kind == .event && automation.eventName == nil)
    }
}

extension API {
    public static func getAutomations(
        organizationID: String,
        filter: AutomationFilter
    ) -> APIRequest<AutomationList> {
        var query: [URLQueryItem] = []
        if filter.isMine {
            query.append(URLQueryItem(name: "owner", value: "me"))
        }
        if let isEnabled = filter.isEnabled {
            query.append(URLQueryItem(name: "enabled", value: isEnabled ? "true" : "false"))
        }
        let search = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            query.append(URLQueryItem(name: "q", value: search))
        }
        return APIRequest(
            method: .get,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/automations",
            query: query
        )
    }

    public static func getAutomation(organizationID: String, id: String) -> APIRequest<Automation> {
        APIRequest(
            method: .get,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/automations/\(encodeURIComponent(id))"
        )
    }

    public static func createAutomation(
        organizationID: String,
        body: [String: JSONValue]
    ) -> APIRequest<Automation> {
        APIRequest.json(
            .post,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/automations",
            body: body
        )
    }

    public static func editAutomation(
        organizationID: String,
        id: String,
        body: [String: JSONValue]
    ) -> APIRequest<Automation> {
        APIRequest.json(
            .patch,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/automations/\(encodeURIComponent(id))",
            body: body
        )
    }

    public static func setAutomationEnabled(
        organizationID: String,
        id: String,
        isEnabled: Bool
    ) -> APIRequest<Automation> {
        APIRequest.json(
            .patch,
            "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/automations/\(encodeURIComponent(id))",
            body: ["enabled": isEnabled]
        )
    }

    public static func runAutomation(organizationID: String, id: String) -> APIRequest<AutomationRun> {
        APIRequest(
            method: .post,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/automations/\(encodeURIComponent(id))/runs"
        )
    }

    public static func deleteAutomation(organizationID: String, id: String) -> APIRequest<EmptyResponse> {
        APIRequest(
            method: .delete,
            path: "/api/experimental/organizations/\(encodeURIComponent(organizationID))/chats/automations/\(encodeURIComponent(id))",
            decoding: .empty
        )
    }
}

extension AuthorizationRequest {
    public static func createAutomations(
        organizationIDs: [String],
        userID: String
    ) -> AuthorizationRequest {
        var checks: [String: AuthorizationCheck] = [:]
        for organizationID in organizationIDs {
            let object = AuthorizationObject(
                resourceType: .chatAutomation,
                ownerID: userID,
                organizationID: organizationID
            )
            checks["\(userID):\(organizationID):create"] = AuthorizationCheck(
                object: object,
                action: .create
            )
        }
        return AuthorizationRequest(checks: checks)
    }

    public static func automationPermissions(_ automations: [Automation]) -> AuthorizationRequest {
        var objects: [String: AuthorizationObject] = [:]
        for automation in automations {
            let pair = "\(automation.ownerID):\(automation.organizationID)"
            objects[pair] = AuthorizationObject(
                resourceType: .chatAutomation,
                ownerID: automation.ownerID,
                organizationID: automation.organizationID
            )
        }
        var checks: [String: AuthorizationCheck] = [:]
        for (pair, object) in objects {
            for action in [RBACAction.run, .update, .delete] {
                checks["\(pair):\(action.rawValue)"] = AuthorizationCheck(object: object, action: action)
            }
        }
        return AuthorizationRequest(checks: checks)
    }
}
