import CoderAPI
import CoderRealtime
import Foundation

/// Plays one scripted outcome per `connect` call and records every request.
/// When the script runs out, the returned stream never finishes, so the
/// reconnect loop parks on it until the consumer stops iterating.
final class ScriptedConnector: WebSocketConnecting, @unchecked Sendable {
    enum Outcome {
        case openThenFrames([String], thenClose: SocketClosed)
        case reject(status: Int?)
    }

    private let lock = NSLock()
    private var script: [Outcome]
    private var recorded: [URLRequest] = []

    init(_ outcomes: [Outcome]) {
        self.script = outcomes
    }

    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        lock.lock()
        recorded.append(request)
        let outcome = script.isEmpty ? nil : script.removeFirst()
        lock.unlock()
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { _ in continuation.finish() }
            switch outcome {
            case .openThenFrames(let frames, let close):
                continuation.yield(.open)
                for frame in frames {
                    continuation.yield(.frame(.text(frame)))
                }
                continuation.finish(throwing: close)
            case .reject(let status):
                continuation.finish(throwing: SocketClosed(httpStatus: status))
            case nil:
                break
            }
        }
    }

    var requests: [URLRequest] {
        lock.withLock { recorded }
    }
}

/// Credential stub: hands out a fixed token, counts refreshes, and can be
/// told to make every refresh fail.
actor StubCredentials: CredentialProvider {
    private(set) var currentToken: String
    private(set) var refreshCount = 0
    private var refreshShouldFail: Bool

    init(token: String, refreshShouldFail: Bool = false) {
        self.currentToken = token
        self.refreshShouldFail = refreshShouldFail
    }

    func accessToken() async throws -> String {
        currentToken
    }

    func refreshedToken(after failedToken: String) async throws -> String {
        refreshCount += 1
        if refreshShouldFail {
            throw CancellationError()
        }
        currentToken = "token-refreshed-\(refreshCount)"
        return currentToken
    }
}

/// Collects the durations the reconnect loop asked to sleep for.
final class RecordedSleeps: @unchecked Sendable {
    private let storage = LockedValue<[Duration]>([])

    var sleep: @Sendable (Duration) async throws -> Void {
        { [storage] duration in
            storage.withLock { $0.append(duration) }
        }
    }

    var values: [Duration] {
        storage.value
    }
}

/// Bounded event collection: reads up to `limit` events, then waits until the
/// reconnect loop has asked for `requiredSleeps` sleeps before breaking the
/// iteration. Without the wait the loop can be cancelled mid-schedule, which
/// would make trailing sleeps flaky.
func collect(
    _ events: AsyncStream<RealtimeEvent>,
    limit: Int,
    requiredSleeps: Int = 0,
    recorder: RecordedSleeps? = nil
) async -> [RealtimeEvent] {
    var collected: [RealtimeEvent] = []
    for await event in events {
        collected.append(event)
        if collected.count >= limit {
            if let recorder {
                let deadline = Date().addingTimeInterval(2)
                while recorder.values.count < requiredSleeps && Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(1))
                }
            }
            break
        }
    }
    return collected
}

let fixedNow = Date(timeIntervalSince1970: 1_000_000)