import CoderAPI
import Foundation
import os
import Synchronization

/// What a reconnecting socket reports to its owner.
public enum RealtimeEvent: Sendable, Equatable {
    /// A handshake succeeded: the first connect or a reconnect.
    case open
    case frame(SocketFrame)
    /// The socket dropped; the next attempt follows the schedule.
    case disconnected(ReconnectSchedule)
    /// The deployment rejected the token and it could not be refreshed. The
    /// loop stops; the session's expiry handling takes over.
    case unauthorized
    /// The server closed the socket for good, as the owner's `stopsOn`
    /// decided. The loop stops without retrying.
    case closed(SocketClosed)
}

/// `createReconnectingWebSocket` (`reconnectingWebSocket.ts:208-294`,
/// docs/05 section 6.1): reconnects on any close or error with the shared
/// backoff, forever, until the consumer stops iterating or a close it
/// marks as final arrives.
///
/// Native difference from the web (docs/05 section 8 note 10): a handshake
/// rejected with 401 refreshes the token before the next attempt, and stops
/// the loop when the refresh fails.
public struct ReconnectingSocket: Sendable {
    /// The handshake to send, and the token it carries for a 401 refresh.
    public typealias Handshake = (request: URLRequest, token: String?)

    private let client: APIClient
    private let makeHandshake: @Sendable () async throws -> Handshake
    private let trigger: ReconnectTrigger?
    private let outbox: SocketOutbox?
    private let stopsOn: @Sendable (SocketClosed) -> Bool
    private let connector: any WebSocketConnecting
    private let backoff: ReconnectBackoff
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> Date
    private let unitRandom: @Sendable () -> Double

    public init(
        client: APIClient,
        request: APIRequest<EmptyResponse>,
        connector: (any WebSocketConnecting)? = nil,
        backoff: ReconnectBackoff = ReconnectBackoff(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = Date.init,
        unitRandom: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }
    ) {
        self.init(
            client: client,
            makeRequest: { request },
            connector: connector,
            backoff: backoff,
            sleep: sleep,
            now: now,
            unitRandom: unitRandom
        )
    }

    /// Builds the request before every attempt, so a stream can resume from
    /// state the consumer advanced (the chat stream's `snapshot_version`).
    /// `trigger` lets the consumer close the current socket and reconnect.
    /// A close that `stopsOn` accepts ends the loop with `.closed`.
    ///
    /// Without a `connector`, the client's transport opens the sockets when
    /// it can (an in-process deployment serves its own), and a
    /// `URLSessionWebSocketConnector` does otherwise.
    public init(
        client: APIClient,
        makeRequest: @escaping @Sendable () async -> APIRequest<EmptyResponse>,
        trigger: ReconnectTrigger? = nil,
        outbox: SocketOutbox? = nil,
        stopsOn: @escaping @Sendable (SocketClosed) -> Bool = { _ in false },
        connector: (any WebSocketConnecting)? = nil,
        backoff: ReconnectBackoff = ReconnectBackoff(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = Date.init,
        unitRandom: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }
    ) {
        self.init(
            client: client,
            makeHandshake: { try await client.webSocketRequest(await makeRequest()) },
            trigger: trigger,
            outbox: outbox,
            stopsOn: stopsOn,
            connector: connector,
            backoff: backoff,
            sleep: sleep,
            now: now,
            unitRandom: unitRandom
        )
    }

    /// Builds the whole handshake before every attempt, for a socket that
    /// may go to another host than the client's. A throw stops the loop
    /// with `.unauthorized`.
    public init(
        client: APIClient,
        makeHandshake: @escaping @Sendable () async throws -> Handshake,
        trigger: ReconnectTrigger? = nil,
        outbox: SocketOutbox? = nil,
        stopsOn: @escaping @Sendable (SocketClosed) -> Bool = { _ in false },
        connector: (any WebSocketConnecting)? = nil,
        backoff: ReconnectBackoff = ReconnectBackoff(),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = Date.init,
        unitRandom: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }
    ) {
        self.client = client
        self.makeHandshake = makeHandshake
        self.trigger = trigger
        self.outbox = outbox
        self.stopsOn = stopsOn
        self.connector = connector ?? (client.transport as? any WebSocketConnecting) ?? URLSessionWebSocketConnector()
        self.backoff = backoff
        self.sleep = sleep
        self.now = now
        self.unitRandom = unitRandom
    }

    /// Runs the connect loop while the returned stream is iterated.
    public func events() -> AsyncStream<RealtimeEvent> {
        AsyncStream { continuation in
            let task = Task { await run(continuation) }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func run(_ continuation: AsyncStream<RealtimeEvent>.Continuation) async {
        defer { continuation.finish() }
        // Retries since the last successful open (`reconnectingWebSocket.ts:48-57`).
        var attempt = 0
        while !Task.isCancelled {
            let handshake: Handshake
            do {
                handshake = try await makeHandshake()
            } catch {
                continuation.yield(.unauthorized)
                return
            }
            let connectionOutbox = trigger == nil ? outbox : outbox ?? SocketOutbox()
            let connection = Task { [connector, outbox = connectionOutbox] () -> (opened: Bool, closed: SocketClosed?) in
                var opened = false
                let signals = outbox.map { connector.connect(handshake.request, outbox: $0) } ?? connector.connect(handshake.request)
                do {
                    for try await signal in signals {
                        switch signal {
                        case .open:
                            opened = true
                            continuation.yield(.open)
                        case .frame(let frame):
                            continuation.yield(.frame(frame))
                        }
                    }
                    return (opened, nil)
                } catch {
                    return (opened, error as? SocketClosed)
                }
            }
            trigger?.install({ connection.cancel() }, ping: connectionOutbox?.ping)
            let (opened, closed) = await withTaskCancellationHandler {
                await connection.value
            } onCancel: {
                connection.cancel()
            }
            trigger?.install(nil)
            if opened { attempt = 0 }
            if Task.isCancelled { return }
            if let closed, stopsOn(closed) {
                continuation.yield(.closed(closed))
                return
            }
            if closed?.httpStatus == 401, let token = handshake.token {
                do {
                    _ = try await client.refreshedToken(after: token)
                } catch {
                    continuation.yield(.unauthorized)
                    return
                }
            }
            Logger.realtime.debug("socket \(handshake.request.url?.path ?? "", privacy: .public) closed, status \(closed?.httpStatus ?? 0), code \(closed?.closeCode ?? 0)")
            attempt += 1
            let delay = backoff.delayMilliseconds(attempt: attempt, unitRandom: unitRandom())
            continuation.yield(.disconnected(ReconnectSchedule(
                attempt: attempt,
                delayMilliseconds: delay,
                retryingAt: now().addingTimeInterval(Double(delay) / 1000),
                isUnreachable: !opened && closed?.httpStatus == nil
            )))
            do { try await sleep(.milliseconds(delay)) } catch { return }
        }
    }
}

extension Logger {
    static let realtime = Logger(subsystem: "com.coder.ios", category: "realtime")
}

/// Lets a socket's consumer drop the current connection, for example after a
/// frame it could not parse, so the loop reconnects with fresh state.
public final class ReconnectTrigger: Sendable {
    private let handler = Mutex<(@Sendable () -> Void)?>(nil)
    private let pinger = Mutex<(@Sendable () async -> Bool)?>(nil)

    public init() {}

    public func reconnect() {
        handler.withLock { $0 }?()
    }

    func install(
        _ next: (@Sendable () -> Void)?,
        ping: (@Sendable () async -> Bool)? = nil
    ) {
        handler.withLock { $0 = next }
        pinger.withLock { $0 = ping }
    }

    public func isAlive(within limit: Duration) async -> Bool {
        guard let ping = pinger.withLock({ $0 }) else { return false }
        return await withCheckedContinuation { continuation in
            let resumed = Mutex(false)
            let resume: @Sendable (Bool) -> Void = { value in
                let first = resumed.withLock { didResume in
                    if didResume { return false }
                    didResume = true
                    return true
                }
                if first { continuation.resume(returning: value) }
            }
            Task { resume(await ping()) }
            Task {
                try? await Task.sleep(for: limit)
                resume(false)
            }
        }
    }
}
