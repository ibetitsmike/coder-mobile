import Foundation
import CoderModels

/// `codersdk.Response`, the error envelope (`codersdk/client.go:793-816`,
/// `site/src/api/errors.ts:10-14`).
public struct APIErrorResponse: Codable, Hashable, Sendable {
    public var message: String
    public var detail: String?
    public var validations: [ValidationError]?
    /// Set on chat lifecycle hook failures: `hook_denied` (403) and
    /// `hook_dispatch_failed` (502) (`codersdk/chats.go:2459-2473`).
    public var kind: String?

    public init(message: String, detail: String? = nil, validations: [ValidationError]? = nil, kind: String? = nil) {
        self.message = message
        self.detail = detail
        self.validations = validations
        self.kind = kind
    }
}

public struct ValidationError: Codable, Hashable, Sendable {
    public var field: String
    public var detail: String

    public init(field: String, detail: String) {
        self.field = field
        self.detail = detail
    }
}

/// Every failure a request can produce.
public enum APIError: Error, Sendable, Equatable {
    /// The server answered with a non-success status. `response` is nil when
    /// the body was not the JSON envelope (for example the plain-text CSRF error).
    case http(status: Int, response: APIErrorResponse?, body: String?)
    /// The request never produced an HTTP response.
    case transport(code: Int, description: String)
    /// A success response whose body did not decode.
    case decoding(description: String)
    /// No credentials are available for an authenticated request.
    case unauthenticated

    public var status: Int? {
        if case .http(let status, _, _) = self { return status }
        return nil
    }

    /// `getErrorMessage` (`site/src/api/errors.ts:74-91`): the envelope message, else nil.
    public var message: String? {
        if case .http(_, let response, _) = self { return response?.message }
        return nil
    }

    /// `getErrorDetail` (`site/src/api/errors.ts:107-137`): `detail`, else the
    /// validation details joined by newlines (`getValidationErrorMessage`).
    public var detail: String? {
        guard case .http(_, let response?, _) = self else { return nil }
        if let detail = response.detail, !detail.isEmpty { return detail }
        if let validations = response.validations, !validations.isEmpty {
            return validations.map(\.detail).joined(separator: "\n")
        }
        return nil
    }
}

/// `getErrorMessage` (`site/src/api/errors.ts:74-91`) for any error.
public func errorMessage(_ error: any Error, fallback: String) -> String {
    (error as? APIError)?.message ?? fallback
}

/// `getErrorDetail` (`site/src/api/errors.ts:107-137`) for any error.
public func errorDetail(_ error: any Error) -> String? {
    (error as? APIError)?.detail
}

/// `ErrorAlert` without debug detail (`components/Alert/ErrorAlert.tsx:12-41`).
public struct ErrorAlertContent: Equatable, Sendable {
    public let message: String
    public let detail: String?
    /// A 403 links to the workspaces list.
    public let showsWorkspacesLink: Bool

    /// `fallback` is "Something went wrong." in the caller's strings.
    public init(_ error: any Error, fallback: String) {
        let apiError = error as? APIError
        let message = apiError?.message.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        let detail = apiError?.detail
        let isForbidden = apiError?.status == 403
        self.message = message
        self.detail = isForbidden || message != detail ? detail : nil
        showsWorkspacesLink = isForbidden
    }
}

/// A request cancelled before the server answered, which the server logs as
/// "canceling statement due to user request".
public func isCancellation(_ error: any Error) -> Bool {
    if error is CancellationError { return true }
    if case APIError.transport(let code, _) = error { return code == NSURLErrorCancelled }
    return (error as? URLError)?.code == .cancelled
}
