import CoderModels
import Foundation

/// Sends one HTTP request. `URLSessionTransport` is the real one; tests stub it.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// `send` that reports how many of the body's bytes have left.
    func send(_ request: URLRequest, onBodySent: @escaping @Sendable (_ bytes: Int64) -> Void) async throws -> (Data, HTTPURLResponse)
}

extension HTTPTransport {
    public func send(_ request: URLRequest, onBodySent: @escaping @Sendable (_ bytes: Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        try await send(request)
    }
}

/// A transport that answers inside the app's process, such as the demo's
/// deployment. What a session fetches outside its `APIClient` goes to this
/// transport too (`ImageFetcher.live`), so a session built on one sends
/// nothing to the network.
public protocol InProcessTransport: HTTPTransport {}

/// `URLSession` with the app's cookie-less configuration.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = URLSession(configuration: APIClient.sessionConfiguration())) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Self.checked(await session.data(for: request, delegate: SameOriginRedirects()))
    }

    public func send(_ request: URLRequest, onBodySent: @escaping @Sendable (_ bytes: Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        try Self.checked(await session.data(for: request, delegate: BodyProgress(onBodySent)))
    }

    private static func checked(_ result: (Data, URLResponse)) throws -> (Data, HTTPURLResponse) {
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

/// Follows a redirect only for a read and only on the same origin. A write's
/// body, such as a refresh token, and the session token go nowhere else. The
/// caller gets a refused redirect as the response.
class SameOriginRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let original = task.originalRequest, let from = original.url, let to = request.url,
              original.httpMethod == "GET", !original.refusesRedirects, let origin = WebOrigin(from), WebOrigin(to) == origin else { return nil }
        let authorization = original.value(forHTTPHeaderField: "Authorization")
        if authorization != nil, !TokenRoute.isAPI(to) { return nil }
        var next = request
        next.setValue(authorization, forHTTPHeaderField: "Authorization")
        return next
    }
}

private final class BodyProgress: SameOriginRedirects, @unchecked Sendable {
    private let onBodySent: @Sendable (Int64) -> Void

    init(_ onBodySent: @escaping @Sendable (Int64) -> Void) { self.onBodySent = onBodySent }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
        onBodySent(totalBytesSent)
    }
}

extension URLRequest {
    private static let refusesRedirectsKey = "com.coder.ios.refusesRedirects"

    var refusesRedirects: Bool { URLProtocol.property(forKey: Self.refusesRedirectsKey, in: self) as? Bool == true }

    mutating func refuseRedirects() {
        guard let request = (self as NSURLRequest).mutableCopy() as? NSMutableURLRequest else { return }
        URLProtocol.setProperty(true, forKey: Self.refusesRedirectsKey, in: request)
        self = request as URLRequest
    }
}
