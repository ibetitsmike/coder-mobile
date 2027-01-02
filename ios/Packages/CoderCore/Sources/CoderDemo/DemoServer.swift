import CoderAPI
import CoderModels
import Foundation

/// A Coder deployment inside the app's process, for the demo. It answers
/// the API client and its sockets from bundled fixtures and from state it
/// keeps in memory, so a demo session reaches no network. The fixtures hold
/// only shapes the server produces; their content is written for the demo.
public final class DemoServer: InProcessTransport {
    /// RFC 2606 reserves `.invalid`: the name never resolves, so a request
    /// that slipped past this server could reach no host.
    public static let baseURL = URL(string: "https://demo.coder.invalid")!
    static let avatarPath = "/demo/avatar.png"

    /// The account every demo session signs in as.
    public let user: User
    let state: LockedValue<DemoState>
    let pacing: DemoPacing
    let now: @Sendable () -> Date
    private let pause: @Sendable (Duration) async throws -> Void

    /// Throws when a bundled fixture is missing or does not decode.
    public init(
        pacing: DemoPacing = .live,
        now: @escaping @Sendable () -> Date = Date.init,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) throws {
        let state = try DemoState(now: now())
        user = state.user
        self.state = LockedValue(state)
        self.pacing = pacing
        self.now = now
        pause = sleep
    }

    /// The routes the app asked for that the demo does not serve, as
    /// "METHOD /path" in the order they were first asked for: what is left
    /// to cover.
    public var unservedRoutes: [String] { state.value.unserved }

    /// What marks a preference a demo session saved on the device: the
    /// demo's host, the IDs of its user, organization, models, chats,
    /// workspaces and projects, and the prefix of every ID made during a
    /// session. They are the same for every demo server, so a new one can
    /// name what an earlier session left behind.
    public var identifiers: [String] {
        let state = state.value
        let models = state.json["chat-models"]?["models"]?.arrayValue ?? []
        return [Self.baseURL.host() ?? "", user.id] + user.organizationIDs + state.chats.map(\.chat.id)
            + (state.workspaces + state.projects + models).compactMap { $0["id"]?.stringValue }
            + [DemoState.createdIDPrefix]
    }

    /// Stops the turns and the builds still playing. Open sockets stay
    /// open and silent until their readers leave.
    public func shutdown() {
        state.withLock { state in
            for index in state.chats.indices {
                state.chats[index].turn?.cancel()
                state.chats[index].turn = nil
            }
            state.runningBuilds.values.forEach { $0.cancel() }
            state.runningBuilds = [:]
        }
    }

    func sleep(_ duration: Duration) async throws {
        try Task.checkCancellation()
        if duration > .zero { try await pause(duration) }
    }

    /// The client of a demo session: every request it sends comes here.
    public func makeClient() -> APIClient {
        APIClient(baseURL: Self.baseURL, credentials: DemoCredentials(), transport: self)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        let response = DemoRequest(request).map(respond) ?? .routeNotFound
        guard let http = HTTPURLResponse(
            url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": response.contentType]
        ) else { throw URLError(.badServerResponse) }
        return (response.body, http)
    }
}

/// The demo's fixed credential. The demo server never answers 401, and
/// nothing can renew the token.
struct DemoCredentials: CredentialProvider {
    func accessToken() async throws -> String { "demo" }
    func refreshedToken(after failedToken: String) async throws -> String { throw APIError.unauthenticated }
}
