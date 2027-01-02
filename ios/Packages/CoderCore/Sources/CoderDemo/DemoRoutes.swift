import CoderAPI
import CoderModels
import Foundation

/// A request to the demo deployment. Nil for any other host.
struct DemoRequest {
    var method: String
    var segments: [String]
    var query: [String: String]
    var headers: [String: String]
    var body: Data

    init?(_ request: URLRequest) {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == DemoServer.baseURL.host()
        else { return nil }
        method = request.httpMethod ?? "GET"
        segments = components.percentEncodedPath.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        // The client writes queries as `URLSearchParams` does, with `+` for a space.
        let pairs = (components.percentEncodedQuery ?? "").split(separator: "&").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0)
            }
            return (parts[0], parts.count > 1 ? parts[1] : "")
        }
        query = Dictionary(pairs) { $1 }
        headers = request.allHTTPHeaderFields ?? [:]
        body = request.httpBody ?? Data()
    }

    /// The body as JSON, nil when it is not JSON.
    var json: JSONValue? {
        try? WireJSON.decoder.decode(JSONValue.self, from: body)
    }

    func decoded<T: Decodable>(_ type: T.Type) -> T? {
        try? WireJSON.decoder.decode(type, from: body)
    }

    /// The values of the pattern's `*` segments when the method and path fit.
    func match(_ method: String, _ pattern: String) -> [String]? {
        let parts = pattern.split(separator: "/")
        guard method == self.method, parts.count == segments.count else { return nil }
        var values: [String] = []
        for (part, segment) in zip(parts, segments) {
            if part == "*" {
                values.append(segment)
            } else if part != segment {
                return nil
            }
        }
        return values
    }

    func integer(_ name: String) -> Int? {
        query[name].flatMap { Int($0) }
    }
}

struct DemoResponse {
    var status: Int
    var body: Data
    var contentType = "application/json"

    static let noContent = DemoResponse(status: 204, body: Data())
    /// `httpapi.Read` on a body it cannot parse.
    static let invalidBody = error(400, "Request body must be valid JSON.")
    /// `httpapi.Forbidden`.
    static let forbidden = error(403, "Forbidden.")

    /// `httpapi.RouteNotFound`.
    static let routeNotFound = error(404, "Route not found.")
    /// `httpapi.ResourceNotFound`.
    static let resourceNotFound = error(404, "Resource not found or you do not have access to this resource")

    static func json(_ value: some Encodable, status: Int = 200) -> DemoResponse {
        do {
            return DemoResponse(status: status, body: try WireJSON.encoder.encode(value))
        } catch {
            // `httpapi.InternalServerError`.
            return .error(500, "An internal server error occurred.", detail: String(describing: error))
        }
    }

    /// The server's `codersdk.Response` envelope.
    static func error(_ status: Int, _ message: String, detail: String? = nil, validations: [ValidationError]? = nil) -> DemoResponse {
        let envelope = APIErrorResponse(message: message, detail: detail, validations: validations)
        return DemoResponse(status: status, body: (try? WireJSON.encoder.encode(envelope)) ?? Data())
    }
}

extension DemoServer {
    /// Every route the app reaches as a member of the demo deployment. Any
    /// other route answers as the server does for a route it does not have,
    /// and is recorded in `unservedRoutes`.
    func respond(to request: DemoRequest) -> DemoResponse {
        if let response = bootstrapRoutes(request) ?? chatRoutes(request) ?? workspaceRoutes(request)
            ?? settingsRoutes(request) ?? projectRoutes(request) {
            return response
        }
        let route = "\(request.method) /\(request.segments.joined(separator: "/"))"
        state.withLock { if !$0.unserved.contains(route) { $0.unserved.append(route) } }
        return .routeNotFound
    }

    private func bootstrapRoutes(_ request: DemoRequest) -> DemoResponse? {
        if request.match("GET", "/api/v2/buildinfo") != nil { return fixture("buildinfo") }
        if request.match("GET", "/api/v2/users/me") != nil { return fixture("user") }
        if request.match("GET", "/api/v2/users/me/ai/spend") != nil { return fixture("ai-spend") }
        if request.match("GET", "/api/v2/users/me/ai/spend/organizations") != nil { return fixture("ai-spend-organizations") }
        if request.match("POST", "/api/v2/authcheck") != nil { return authorization(request) }
        if request.match("GET", "/api/v2/experiments") != nil { return fixture("experiments") }
        if request.match("GET", "/api/v2/entitlements") != nil { return fixture("entitlements") }
        if request.match("GET", "/api/v2/organizations") != nil { return fixture("organizations") }
        if request.match("GET", "/api/v2/organizations/*/chats/models") != nil { return fixture("chat-models") }
        if let path = request.match("GET", "/api/v2/organizations/*/chats/models/*") {
            let models = state.value.json["chat-models"]?["models"]?.arrayValue ?? []
            return models.first { $0["id"]?.stringValue == path[1] }.map { .json($0) } ?? .resourceNotFound
        }
        if request.match("GET", "/api/v2/ai/providers") != nil { return fixture("ai-providers") }
        if request.match("GET", "/api/v2/notifications/inbox") != nil { return inboxPage(request) }
        if request.match("PUT", "/api/v2/notifications/inbox/mark-all-as-read") != nil {
            let now = now()
            state.withLock { state in
                for index in state.inbox.indices where state.inbox[index].readAt == nil {
                    state.inbox[index].readAt = Timestamp(date: now)
                }
            }
            return .noContent
        }
        if let path = request.match("PUT", "/api/v2/notifications/inbox/*/read-status") { return setInboxReadStatus(path[0], request) }
        if let path = request.match("GET", "/icon/*") { return icon(path[0]) }
        if request.match("GET", DemoServer.avatarPath) != nil {
            return DemoFixtures.image("avatar-duck").map { DemoResponse(status: 200, body: $0, contentType: "image/png") } ?? .routeNotFound
        }
        return nil
    }

    /// `listInboxNotifications` (`coderd/inboxnotifications.go:301-389`):
    /// 25 at most, newest first, before `starting_before` when it is set.
    private func inboxPage(_ request: DemoRequest) -> DemoResponse {
        state.withLock { state in
            var rows = state.inbox
            if let before = request.query["starting_before"] {
                guard let anchor = rows.first(where: { $0.id == before }) else { return .json(ListInboxNotificationsResponse(notifications: [])) }
                rows = rows.filter { $0.createdAt < anchor.createdAt }
            }
            switch request.query["read_status"] {
            case "read": rows = rows.filter(\.isRead)
            case "unread": rows = rows.filter { !$0.isRead }
            default: break
            }
            if let templates = request.query["templates"]?.split(separator: ",").map(String.init) {
                rows = rows.filter { templates.contains($0.templateID) }
            }
            return .json(ListInboxNotificationsResponse(
                notifications: Array(rows.prefix(25)),
                unreadCount: state.inbox.count { !$0.isRead }
            ))
        }
    }

    /// `updateInboxNotificationReadStatus` (`coderd/inboxnotifications.go:391-463`).
    private func setInboxReadStatus(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let body = request.decoded(UpdateInboxNotificationReadStatusRequest.self) else { return .invalidBody }
        let now = now()
        return state.withLock { state in
            guard let index = state.inbox.firstIndex(where: { $0.id == id }) else { return .resourceNotFound }
            state.inbox[index].readAt = body.isRead ? Timestamp(date: now) : nil
            return .json(UpdateInboxNotificationReadStatusResponse(
                notification: state.inbox[index],
                unreadCount: state.inbox.count { !$0.isRead }
            ))
        }
    }

    /// The body of a fixture that no route changes.
    func fixture(_ name: String) -> DemoResponse {
        state.value.json[name].map { .json($0) } ?? .routeNotFound
    }

    /// The entry of a fixture that is an object keyed by an ID.
    func fixture(_ name: String, key: String) -> DemoResponse {
        state.value.json[name]?[key].map { .json($0) } ?? .resourceNotFound
    }

    /// `/icon/demo-storefront.png` is the bundled `icon-storefront.png`;
    /// any other name is one of Coder's built-in icons.
    private func icon(_ file: String) -> DemoResponse {
        if file.hasPrefix("demo-"), file.hasSuffix(".png"),
           let data = DemoFixtures.image("icon-" + file.dropFirst(5).dropLast(4)) {
            return DemoResponse(status: 200, body: data, contentType: "image/png")
        }
        guard let data = DemoFixtures.builtinIcon(file) else { return .routeNotFound }
        return DemoResponse(status: 200, body: data, contentType: file.hasSuffix(".svg") ? "image/svg+xml" : "image/png")
    }

    /// The demo user is a member: a check passes when its object belongs to
    /// the user, and deployment-wide objects are refused. Nothing can be
    /// shared, as there is nobody to share with and no page a link could open.
    private func authorization(_ request: DemoRequest) -> DemoResponse {
        guard let checks = request.json?["checks"]?.objectValue else { return .invalidBody }
        return .json(checks.mapValues { [userID = user.id] check in
            let owner = check["object"]?["owner_id"]?.stringValue
            return check["action"]?.stringValue != "share" && (owner == "me" || owner == userID)
        })
    }
}
