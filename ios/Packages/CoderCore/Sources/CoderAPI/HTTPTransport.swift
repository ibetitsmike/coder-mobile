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
        try Self.checked(await session.data(for: request))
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

private final class BodyProgress: NSObject, URLSessionTaskDelegate {
    private let onBodySent: @Sendable (Int64) -> Void

    init(_ onBodySent: @escaping @Sendable (Int64) -> Void) { self.onBodySent = onBodySent }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
        onBodySent(totalBytesSent)
    }
}
