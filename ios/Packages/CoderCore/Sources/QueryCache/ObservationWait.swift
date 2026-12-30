import Observation
import Synchronization

/// Returns once `condition` holds or the calling task is cancelled,
/// rechecking whenever an observable value it read changes.
@MainActor
public func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    while !Task.isCancelled, !condition() {
        let wake = Wake()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                wake.arm(continuation)
                withObservationTracking { _ = condition() } onChange: { wake.fire() }
            }
        } onCancel: {
            wake.fire()
        }
    }
}

/// Returns once the calling task is cancelled.
@MainActor
public func waitUntilCancelled() async {
    await waitUntil { false }
}

/// Resumes its continuation once, whether it fires before or after arming.
private final class Wake: Sendable {
    private enum State {
        case idle
        case armed(CheckedContinuation<Void, Never>)
        case fired
    }

    private let state = Mutex(State.idle)

    func arm(_ continuation: CheckedContinuation<Void, Never>) {
        let resumeNow = state.withLock { state in
            if case .fired = state { return true }
            state = .armed(continuation)
            return false
        }
        if resumeNow { continuation.resume() }
    }

    func fire() {
        let continuation = state.withLock { state -> CheckedContinuation<Void, Never>? in
            defer { state = .fired }
            if case .armed(let continuation) = state { return continuation }
            return nil
        }
        continuation?.resume()
    }
}
