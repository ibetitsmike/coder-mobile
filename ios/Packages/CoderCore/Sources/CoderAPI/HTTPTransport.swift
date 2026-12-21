import Foundation

/// Sends one HTTP request. `URLSessionTransport` is the real one; tests stub it.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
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
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}
