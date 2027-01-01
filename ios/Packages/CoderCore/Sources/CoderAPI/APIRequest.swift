import Foundation
import CoderModels

public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
}

/// How a successful response body is turned into the request's `Response`.
public enum ResponseDecoding: Sendable {
    /// JSON decoded into `Response`.
    case json
    /// No body is expected (204, or a body the web ignores). `Response` is `EmptyResponse`.
    case empty
    /// Raw bytes. `Response` is `Data`.
    case data
}

/// Marker for requests whose successful response carries nothing the app uses.
public struct EmptyResponse: Decodable, Sendable, Equatable {
    public init() {}
}

/// One HTTP request the app makes, described independently of any session.
///
/// Builders live in `API` extensions named after the `site/src/api/api.ts`
/// function they mirror, so both codebases grep the same way. Golden tests
/// assert the `URLRequest` each builder produces.
public struct APIRequest<Response: Sendable>: Sendable {
    public var method: HTTPMethod
    public var path: String
    public var query: [URLQueryItem]
    public var body: Data?
    public var contentType: String?
    public var headers: [String: String]
    public var decoding: ResponseDecoding
    /// False for the few routes that need no token (build info, OAuth2 discovery).
    public var requiresAuth: Bool
    /// How long the connection may stay silent, or nil for the system's 60 seconds.
    public var idleTimeout: TimeInterval?
    /// The longest body of the answer, in bytes.
    public var responseLimit: Int
    /// Whether a redirect within the API may be followed.
    public var followsRedirects = true

    public init(
        method: HTTPMethod,
        path: String,
        query: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = nil,
        headers: [String: String] = [:],
        decoding: ResponseDecoding = .json,
        requiresAuth: Bool = true,
        idleTimeout: TimeInterval? = nil,
        responseLimit: Int = ResponseLimit.standard
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
        self.contentType = contentType
        self.headers = headers
        self.decoding = decoding
        self.requiresAuth = requiresAuth
        self.idleTimeout = idleTimeout
        self.responseLimit = responseLimit
    }

    public var withoutRedirects: Self {
        var request = self
        request.followsRedirects = false
        return request
    }

    /// Builds the `URLRequest` against a deployment base URL, without auth.
    public func urlRequest(baseURL: URL) -> URLRequest {
        var url = baseURL.absoluteString
        while url.hasSuffix("/") { url.removeLast() }
        url += path
        if !query.isEmpty {
            url += "?" + FormURLEncoding.encode(query)
        }
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method.rawValue
        request.httpBody = body
        if !followsRedirects { request.refuseRedirects() }
        if let idleTimeout { request.timeoutInterval = idleTimeout }
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }
}

extension APIRequest {
    /// A request with a JSON body, encoded the way `axios` sends it.
    static func json(
        _ method: HTTPMethod,
        _ path: String,
        query: [URLQueryItem] = [],
        body: some Encodable,
        decoding: ResponseDecoding = .json,
        requiresAuth: Bool = true
    ) -> APIRequest {
        APIRequest(
            method: method,
            path: path,
            query: query,
            body: try? WireJSON.encoder.encode(body),
            contentType: "application/json",
            decoding: decoding,
            requiresAuth: requiresAuth
        )
    }
}

/// Namespace for request builders. Each builder is named after the
/// `site/src/api/api.ts` method it mirrors.
public enum API {}

/// Mirrors `getURLWithSearchParams` (`site/src/api/api.ts:134-151`): keys whose
/// value is missing or empty are dropped, the rest keep insertion order.
public struct SearchParams {
    public private(set) var items: [URLQueryItem] = []

    public init() {}

    public mutating func add(_ name: String, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        items.append(URLQueryItem(name: name, value: value))
    }

    public mutating func add(_ name: String, _ value: Int?) {
        add(name, value.map(String.init))
    }

    public mutating func add(_ name: String, _ value: Bool?) {
        add(name, value.map { $0 ? "true" : "false" })
    }
}

/// `application/x-www-form-urlencoded` serialization as `URLSearchParams`
/// performs it, so query strings match the web byte for byte.
public enum FormURLEncoding {
    public static func encode(_ items: [URLQueryItem]) -> String {
        items.map { "\(encodeComponent($0.name))=\(encodeComponent($0.value ?? ""))" }.joined(separator: "&")
    }

    public static func encodeComponent(_ string: String) -> String {
        var result = ""
        for byte in string.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "*"), UInt8(ascii: "-"),
                 UInt8(ascii: "."), UInt8(ascii: "_"):
                result.unicodeScalars.append(Unicode.Scalar(byte))
            case UInt8(ascii: " "):
                result += "+"
            default:
                result += String(format: "%%%02X", byte)
            }
        }
        return result
    }
}
