import CoderAPI
import Foundation
import Synchronization

/// One frame received on a socket.
public enum SocketFrame: Sendable, Equatable {
    case text(String)
    case binary(Data)

    public var data: Data {
        switch self {
        case .text(let string): Data(string.utf8)
        case .binary(let data): data
        }
    }
}

/// What an open attempt reports before it ends.
public enum SocketSignal: Sendable, Equatable {
    /// The handshake succeeded.
    case open
    case frame(SocketFrame)
}

/// Why a socket ended. A rejected handshake carries its HTTP status, which a
/// native client can read and a browser cannot (docs/05 section 8 note 10).
public struct SocketClosed: Error, Sendable, Equatable {
    public var httpStatus: Int?
    public var closeCode: Int?
    public var reason: String?

    public init(httpStatus: Int? = nil, closeCode: Int? = nil, reason: String? = nil) {
        self.httpStatus = httpStatus
        self.closeCode = closeCode
        self.reason = reason
    }
}

/// Opens one WebSocket. The stream yields `.open` after the handshake, then
/// frames, and ends by throwing `SocketClosed`. Cancelling the consumer
/// closes the socket.
public protocol WebSocketConnecting: Sendable {
    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error>
    /// The same, for a two-way socket: while it is open, `outbox` sends on it.
    func connect(_ request: URLRequest, outbox: SocketOutbox) -> AsyncThrowingStream<SocketSignal, any Error>
}

extension WebSocketConnecting {
    public func connect(_ request: URLRequest, outbox: SocketOutbox) -> AsyncThrowingStream<SocketSignal, any Error> {
        connect(request)
    }
}

/// Sends frames on whichever connection of a reconnecting socket is open
/// (the git watch's `{"type":"refresh"}`, docs/05 section 4; terminal input,
/// docs/08 section 6.2).
public final class SocketOutbox: Sendable {
    private let sender = Mutex<(@Sendable (SocketFrame) -> Void)?>(nil)
    private let pinger = Mutex<(@Sendable (@escaping @Sendable (Bool) -> Void) -> Void)?>(nil)

    public init() {}

    /// False when no connection is open, like the web's `sendMessage`
    /// (`useGitWatcher.ts:69-75`).
    @discardableResult
    public func send(_ text: String) -> Bool {
        send(frame: .text(text))
    }

    @discardableResult
    public func send(frame: SocketFrame) -> Bool {
        guard let send = sender.withLock({ $0 }) else { return false }
        send(frame)
        return true
    }

    public func install(_ next: (@Sendable (SocketFrame) -> Void)?) {
        sender.withLock { $0 = next }
    }

    public func installPing(_ next: (@Sendable (@escaping @Sendable (Bool) -> Void) -> Void)?) {
        pinger.withLock { $0 = next }
    }

    public func ping() async -> Bool {
        guard let ping = pinger.withLock({ $0 }) else { return false }
        return await withCheckedContinuation { continuation in
            ping { continuation.resume(returning: $0) }
        }
    }
}

/// `URLSessionWebSocketTask` with a 4 MiB message limit (docs/05 section 8
/// note 9). URLSession answers server pings itself, which keeps coderd's
/// 15 second liveness probe satisfied (note 7). No cookies and no `Origin`
/// header are sent (notes 4 and 5).
public struct URLSessionWebSocketConnector: WebSocketConnecting {
    public var maximumMessageSize: Int

    public init(maximumMessageSize: Int = 4 * 1024 * 1024) {
        self.maximumMessageSize = maximumMessageSize
    }

    public func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        connect(request, outbox: SocketOutbox())
    }

    public func connect(_ request: URLRequest, outbox: SocketOutbox) -> AsyncThrowingStream<SocketSignal, any Error> {
        AsyncThrowingStream { continuation in
            let delegate = SocketDelegate(continuation: continuation, outbox: outbox)
            let session = URLSession(configuration: APIClient.sessionConfiguration(), delegate: delegate, delegateQueue: nil)
            let task = session.webSocketTask(with: request)
            task.maximumMessageSize = maximumMessageSize
            continuation.onTermination = { _ in
                outbox.install(nil)
                outbox.installPing(nil)
                task.cancel(with: .normalClosure, reason: nil)
                session.invalidateAndCancel()
            }
            task.resume()
        }
    }
}

private final class SocketDelegate: NSObject, URLSessionWebSocketDelegate, Sendable {
    private let continuation: AsyncThrowingStream<SocketSignal, any Error>.Continuation
    private let outbox: SocketOutbox

    init(continuation: AsyncThrowingStream<SocketSignal, any Error>.Continuation, outbox: SocketOutbox) {
        self.continuation = continuation
        self.outbox = outbox
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        outbox.install { frame in
            switch frame {
            case .text(let text): webSocketTask.send(.string(text)) { _ in }
            case .binary(let data): webSocketTask.send(.data(data)) { _ in }
            }
        }
        outbox.installPing { report in
            let pingResumed = Mutex(false)
            webSocketTask.sendPing { error in
                let first = pingResumed.withLock { resumed in
                    if resumed { return false }
                    resumed = true
                    return true
                }
                if first { report(error == nil) }
            }
        }
        continuation.yield(.open)
        receive(webSocketTask)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        continuation.finish(throwing: SocketClosed(
            closeCode: closeCode.rawValue,
            reason: reason.flatMap { String(data: $0, encoding: .utf8) }
        ))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let status = (task.response as? HTTPURLResponse)?.statusCode
        continuation.finish(throwing: SocketClosed(
            httpStatus: status == 101 ? nil : status,
            reason: error.map { ($0 as NSError).localizedDescription }
        ))
    }

    /// The handshake carries the session token, so it follows no redirect.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }

    private func receive(_ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.string(let text)):
                continuation.yield(.frame(.text(text)))
                receive(task)
            case .success(.data(let data)):
                continuation.yield(.frame(.binary(data)))
                receive(task)
            case .success:
                receive(task)
            case .failure(let error):
                let status = (task.response as? HTTPURLResponse)?.statusCode
                // A peer's close fails the pending receive before
                // `didCloseWith` runs, so the close frame's reason (a PTY's
                // exit code) is only on the task here.
                let isClosed = task.closeCode != .invalid
                continuation.finish(throwing: SocketClosed(
                    httpStatus: status == 101 ? nil : status,
                    closeCode: isClosed ? task.closeCode.rawValue : nil,
                    reason: isClosed
                        ? task.closeReason.map { String(decoding: $0, as: UTF8.self) } ?? ""
                        : (error as NSError).localizedDescription
                ))
            }
        }
    }
}
