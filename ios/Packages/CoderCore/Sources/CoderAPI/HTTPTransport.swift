import CoderModels
import Foundation

/// Sends one HTTP request. `URLSessionTransport` is the real one; tests stub it.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// `send` that reports how many of the body's bytes have left.
    func send(_ request: URLRequest, onBodySent: @escaping @Sendable (_ bytes: Int64) -> Void) async throws -> (Data, HTTPURLResponse)
    /// Throws `URLError.dataLengthExceedsMaximum` when the unpacked body is longer than `limit` bytes.
    func send(_ request: URLRequest, limit: Int, onBodySent: (@Sendable (_ bytes: Int64) -> Void)?) async throws -> (Data, HTTPURLResponse)
}

/// The longest body of an answer, in unpacked bytes. The same as on Android.
public enum ResponseLimit {
    public static let standard = 8 * 1024 * 1024
    public static let signIn = 1024 * 1024
    /// A recording is the longest file a chat stores (`MaxRecordingSize` in coder/coder).
    public static let chatFile = 100 * 1024 * 1024
}

extension HTTPTransport {
    public func send(_ request: URLRequest, onBodySent: @escaping @Sendable (_ bytes: Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        try await send(request)
    }

    public func send(
        _ request: URLRequest, limit: Int, onBodySent: (@Sendable (_ bytes: Int64) -> Void)?
    ) async throws -> (Data, HTTPURLResponse) {
        let result = if let onBodySent { try await send(request, onBodySent: onBodySent) } else { try await send(request) }
        guard result.0.count <= limit else { throw URLError(.dataLengthExceedsMaximum) }
        return result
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
        try await send(request, limit: ResponseLimit.standard, onBodySent: nil)
    }

    public func send(_ request: URLRequest, onBodySent: @escaping @Sendable (_ bytes: Int64) -> Void) async throws -> (Data, HTTPURLResponse) {
        try await send(request, limit: ResponseLimit.standard, onBodySent: onBodySent)
    }

    public func send(
        _ request: URLRequest, limit: Int, onBodySent: (@Sendable (_ bytes: Int64) -> Void)?
    ) async throws -> (Data, HTTPURLResponse) {
        let task = session.dataTask(with: request)
        let load = LimitedLoad(limit: limit, onBodySent: onBodySent)
        task.delegate = load
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                load.start(task, continuation)
            }
        } onCancel: {
            task.cancel()
        }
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

/// Collects a body and ends the request once it is too long, while it still arrives.
private final class LimitedLoad: SameOriginRedirects, URLSessionDataDelegate, @unchecked Sendable {
    private struct State {
        var continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>?
        var data = Data()
        var isTooLong = false
        /// A task that is cancelled before it starts ends at once.
        var hasEnded = false
    }

    private let limit: Int
    private let onBodySent: (@Sendable (Int64) -> Void)?
    private let state = LockedValue(State())

    init(limit: Int, onBodySent: (@Sendable (Int64) -> Void)?) {
        self.limit = limit
        self.onBodySent = onBodySent
    }

    func start(_ task: URLSessionDataTask, _ continuation: CheckedContinuation<(Data, HTTPURLResponse), any Error>) {
        let hasEnded = state.withLock { state in
            if !state.hasEnded { state.continuation = continuation }
            return state.hasEnded
        }
        if hasEnded { continuation.resume(throwing: URLError(.cancelled)) } else { task.resume() }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let isTooLong = state.withLock { state in
            guard !state.isTooLong else { return true }
            state.isTooLong = state.data.count + data.count > limit
            if state.isTooLong { state.data = Data() } else { state.data.append(data) }
            return state.isTooLong
        }
        if isTooLong { dataTask.cancel() }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
        onBodySent?(totalBytesSent)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, data, isTooLong) = state.withLock { state in
            defer { state = State(hasEnded: true) }
            return (state.continuation, state.data, state.isTooLong)
        }
        if isTooLong {
            continuation?.resume(throwing: URLError(.dataLengthExceedsMaximum))
        } else if let error {
            continuation?.resume(throwing: error)
        } else if let response = task.response as? HTTPURLResponse {
            continuation?.resume(returning: (data, response))
        } else {
            continuation?.resume(throwing: URLError(.badServerResponse))
        }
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
