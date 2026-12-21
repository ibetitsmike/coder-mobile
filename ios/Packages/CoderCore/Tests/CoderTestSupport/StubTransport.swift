import CoderAPI
import CoderAuth
import Foundation

/// A scripted server. Each request is matched by method and path; the
/// handler may inspect the request. Records every request in order.
public final class StubTransport: HTTPTransport, @unchecked Sendable {
    public typealias Handler = @Sendable (URLRequest) async throws -> (Int, Data)
    private let lock = NSLock()
    private var routes: [String: Handler] = [:]
    private var recorded: [URLRequest] = []

    public init() {}

    public func on(_ method: String, _ path: String, _ handler: @escaping Handler) {
        lock.withLock { routes["\(method) \(path)"] = handler }
    }

    public func on(_ method: String, _ path: String, status: Int, _ body: Data = Data()) {
        on(method, path) { _ in (status, body) }
    }

    public func on(_ method: String, _ path: String, status: Int, json: String) {
        on(method, path, status: status, Data(json.utf8))
    }

    public var requests: [URLRequest] { lock.withLock { recorded } }

    public func count(_ method: String, _ path: String) -> Int {
        requests.filter { $0.httpMethod == method && $0.url?.path() == path }.count
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let key = "\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")"
        let handler = lock.withLock { () -> Handler? in
            recorded.append(request)
            return routes[key]
        }
        guard let handler else { throw URLError(.cannotConnectToHost) }
        let (status, data) = try await handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        return (data, response)
    }
}

extension URLRequest {
    public var bodyString: String { httpBody.map { String(decoding: $0, as: UTF8.self) } ?? "" }

    public var formFields: [String: String] {
        var fields: [String: String] = [:]
        for pair in bodyString.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            let name = parts[0].removingPercentEncoding ?? parts[0]
            let value = parts.count > 1 ? (parts[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? parts[1]) : ""
            fields[name] = value
        }
        return fields
    }
}

public let localBase = URL(string: "http://127.0.0.1:3000")!
public let localDeployment = DeploymentID(baseURL: localBase)!

public func tokenJSON(access: String, refresh: String) -> String {
    #"{"access_token":"\#(access)","token_type":"Bearer","expires_in":86400,"refresh_token":"\#(refresh)","scope":"coder:all","expiry":"2026-11-21T15:19:28Z"}"#
}
