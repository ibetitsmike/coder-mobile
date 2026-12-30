import Foundation

/// How a render in an offscreen web page ended.
package enum WebRenderResult<Value: Sendable>: Sendable {
    case finished(Value)
    /// The page threw, or its process died.
    case failed
    case timedOut
}

/// Races `work` against `timeout` without waiting for the loser: a hung page
/// may never answer.
@MainActor
package func raceWebRender<Value: Sendable>(
    _ timeout: Duration,
    _ work: @escaping @MainActor () async throws -> Value
) async -> WebRenderResult<Value> {
    let once = ResumeOnce<WebRenderResult<Value>>()
    return await withCheckedContinuation { continuation in
        once.continuation = continuation
        let worker = Task { @MainActor in
            let result: WebRenderResult<Value>
            do { result = .finished(try await work()) } catch { result = .failed }
            once.resume(result)
        }
        Task { @MainActor in
            try? await Task.sleep(for: timeout)
            worker.cancel()
            once.resume(.timedOut)
        }
    }
}

@MainActor
private final class ResumeOnce<Value: Sendable> {
    var continuation: CheckedContinuation<Value, Never>?

    func resume(_ value: Value) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}
