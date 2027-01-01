import CoderAPI
import CoderModels
import Foundation

/// Sends auth requests and maps every outcome to `AuthFailure`, recording the
/// last request for diagnostics. Never logs or records tokens.
public final class OAuth2HTTP: Sendable {
    private let transport: any HTTPTransport
    private let userAgent: String
    private let lastRecord = LockedValue<AuthRequestRecord?>(nil)

    public init(transport: any HTTPTransport = URLSessionTransport(), userAgent: String = APIClient.defaultUserAgent) {
        self.transport = transport
        self.userAgent = userAgent
    }

    public var lastRequest: AuthRequestRecord? { lastRecord.value }

    /// Sends the request; returns the body and status for any HTTP response.
    public func send(_ request: URLRequest) async throws(AuthFailure) -> (Data, HTTPURLResponse) {
        var request = request
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path() ?? ""
        do {
            let (data, response) = try await transport.send(request, limit: ResponseLimit.signIn, onBodySent: nil)
            let error = (200..<300).contains(response.statusCode) ? nil : Self.oauthError(data)
            lastRecord.value = AuthRequestRecord(method: method, path: path, status: response.statusCode, detail: error?.error.rawValue)
            return (data, response)
        } catch {
            let nsError = error as NSError
            lastRecord.value = AuthRequestRecord(method: method, path: path, status: nil, detail: Self.transportName(nsError))
            if nsError.code == NSURLErrorDataLengthExceedsMaximum { throw .notCoder }
            throw .network(code: nsError.code, description: nsError.localizedDescription)
        }
    }

    /// Sends the request and decodes a 2xx JSON body, mapping errors.
    public func decode<T: Decodable>(_ type: T.Type, _ request: URLRequest) async throws(AuthFailure) -> T {
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            throw Self.failure(status: response.statusCode, data: data)
        }
        do {
            return try WireJSON.decoder.decode(T.self, from: data)
        } catch {
            // It can hold tokens, and the body of a failure is part of the diagnostics.
            throw .unexpectedResponse(status: response.statusCode, body: nil)
        }
    }

    /// The failure for a non-2xx response.
    public static func failure(status: Int, data: Data) -> AuthFailure {
        if status == 429 { return .rateLimited }
        if let error = oauthError(data) {
            if error.error == .temporarilyUnavailable { return .rateLimited }
            return .oauth(status: status, error: error)
        }
        return .unexpectedResponse(status: status, body: snippet(data))
    }

    static func oauthError(_ data: Data) -> OAuth2Error? {
        try? WireJSON.decoder.decode(OAuth2Error.self, from: data)
    }

    static func snippet(_ data: Data) -> String? {
        String(data: data.prefix(512), encoding: .utf8)
    }

    /// A short name for the diagnostics line, like `ETIMEDOUT`.
    static func transportName(_ error: NSError) -> String {
        guard error.domain == NSURLErrorDomain else { return "\(error.domain) \(error.code)" }
        switch error.code {
        case NSURLErrorTimedOut: return "ETIMEDOUT"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "ENOTFOUND"
        case NSURLErrorCannotConnectToHost: return "ECONNREFUSED"
        case NSURLErrorNetworkConnectionLost: return "ECONNRESET"
        case NSURLErrorNotConnectedToInternet: return "ENETUNREACH"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid,
             NSURLErrorServerCertificateHasUnknownRoot:
            return "TLS"
        case NSURLErrorAppTransportSecurityRequiresSecureConnection: return "ATS"
        default: return "NSURLError \(error.code)"
        }
    }
}
