import CoderModels
import Foundation

/// Fetches the images chat Markdown and icons link to. Only a chat file gets
/// the bearer token (`TokenRoute`): an image can point at a workspace app on
/// the deployment, which would receive it. A deployment image never follows a
/// redirect off the deployment. Images elsewhere are fetched only after the
/// reader asks. Reading stops at `byteLimit`.
public final class ImageFetcher: Sendable {
    public enum Failure: Error, Equatable {
        case notAllowed
        case redirectRefused
        case status(Int)
        case tooLarge
    }

    public static let defaultByteLimit = 10 * 1024 * 1024

    public let origin: URL
    public let byteLimit: Int
    private let token: @Sendable () async throws -> String
    private let session: URLSession?
    private let transport: (any HTTPTransport)?
    private let userAgent: String

    public init(
        origin: URL,
        token: @escaping @Sendable () async throws -> String,
        configuration: URLSessionConfiguration = APIClient.sessionConfiguration(),
        userAgent: String = APIClient.defaultUserAgent,
        byteLimit: Int = ImageFetcher.defaultByteLimit
    ) {
        self.origin = origin
        self.token = token
        configuration.urlCredentialStorage = nil
        session = URLSession(configuration: configuration)
        transport = nil
        self.userAgent = userAgent
        self.byteLimit = byteLimit
    }

    /// Fetches every image from `transport` and opens no `URLSession`.
    public init(
        origin: URL,
        token: @escaping @Sendable () async throws -> String,
        transport: any InProcessTransport,
        userAgent: String = APIClient.defaultUserAgent,
        byteLimit: Int = ImageFetcher.defaultByteLimit
    ) {
        self.origin = origin
        self.token = token
        session = nil
        self.transport = transport
        self.userAgent = userAgent
        self.byteLimit = byteLimit
    }

    deinit {
        session?.finishTasksAndInvalidate()
    }

    public static func live(client: APIClient) -> ImageFetcher {
        if let transport = client.transport as? any InProcessTransport {
            return ImageFetcher(origin: client.baseURL, token: { try await client.accessToken() }, transport: transport)
        }
        return ImageFetcher(origin: client.baseURL, token: { try await client.accessToken() })
    }

    /// An image on the deployment.
    public func fetchSameOrigin(_ url: URL) async throws -> Data {
        guard let deployment = WebOrigin(origin), WebOrigin(url) == deployment else { throw Failure.notAllowed }
        var request = request(url)
        if TokenRoute.isChatFile(url) {
            request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        }
        return try await read(request, redirects: RedirectGuard(allowedOrigin: deployment))
    }

    /// An image elsewhere, after the reader's consent.
    public func fetchExternal(_ url: URL) async throws -> Data {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { throw Failure.notAllowed }
        return try await read(request(url), redirects: RedirectGuard(allowedOrigin: nil))
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        return request
    }

    private func read(_ request: URLRequest, redirects: RedirectGuard) async throws -> Data {
        guard let session else {
            guard let (data, response) = try await transport?.send(request) else { throw Failure.notAllowed }
            guard (200..<300).contains(response.statusCode) else { throw Failure.status(response.statusCode) }
            if data.count > byteLimit { throw Failure.tooLarge }
            return data
        }
        let (bytes, response) = try await session.bytes(for: request, delegate: redirects)
        if redirects.refused { throw Failure.redirectRefused }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else { throw Failure.status(http.statusCode) }
        if http.expectedContentLength > Int64(byteLimit) { throw Failure.tooLarge }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > byteLimit { throw Failure.tooLarge }
        }
        return data
    }
}

/// Follows a deployment image's redirects only within the deployment, and
/// other images' anywhere. The token stays only from one chat file to another.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    private let allowedOrigin: WebOrigin?
    private let state = LockedValue(false)

    init(allowedOrigin: WebOrigin?) {
        self.allowedOrigin = allowedOrigin
    }

    var refused: Bool { state.value }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let allowedOrigin else {
            var next = request
            next.setValue(nil, forHTTPHeaderField: "Authorization")
            return next
        }
        guard let url = request.url, WebOrigin(url) == allowedOrigin else {
            state.value = true
            return nil
        }
        var next = request
        let token = TokenRoute.isChatFile(url) ? task.originalRequest?.value(forHTTPHeaderField: "Authorization") : nil
        next.setValue(token, forHTTPHeaderField: "Authorization")
        return next
    }
}
