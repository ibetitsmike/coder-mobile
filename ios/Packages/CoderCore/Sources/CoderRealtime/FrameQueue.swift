import Synchronization

/// Hands what a socket received to one reader. The writer waits for `room()` before it receives
/// more, so a reader that falls behind slows the server down, and nothing is dropped.
final class FrameQueue<Element: Sendable>: Sendable {
    /// The same as on Android.
    static var capacity: Int { 4 }

    private struct State {
        var elements: [Element] = []
        var end: Result<Void, any Error>?
        var reader: CheckedContinuation<Void, Never>?
        var writer: CheckedContinuation<Void, Never>?
        var isWriterCancelled = false
        var onEnd: (@Sendable () -> Void)?

        mutating func takeReader() -> CheckedContinuation<Void, Never>? {
            defer { reader = nil }
            return reader
        }

        mutating func takeWriter() -> CheckedContinuation<Void, Never>? {
            defer { writer = nil }
            return writer
        }
    }

    private let state = Mutex(State())

    /// Runs once, when the writer finished or the reader left. At once if that was before.
    func setOnEnd(_ onEnd: @escaping @Sendable () -> Void) {
        let hasEnded = state.withLock { state in
            if state.end == nil { state.onEnd = onEnd }
            return state.end != nil
        }
        if hasEnded { onEnd() }
    }

    // MARK: Writer

    /// Takes one element more than the capacity at most, when the writer waits for room after each.
    func push(_ element: Element) {
        state.withLock { state -> CheckedContinuation<Void, Never>? in
            guard state.end == nil else { return nil }
            state.elements.append(element)
            return state.takeReader()
        }?.resume()
    }

    /// Returns when the reader caught up, when the queue ended or when the writer's task is cancelled.
    func room() async {
        state.withLock { $0.isWriterCancelled = false }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let goesOn = state.withLock { state in
                    if state.elements.count < Self.capacity || state.end != nil || state.isWriterCancelled { return true }
                    state.writer = continuation
                    return false
                }
                if goesOn { continuation.resume() }
            }
        } onCancel: {
            state.withLock { state in
                state.isWriterCancelled = true
                return state.takeWriter()
            }?.resume()
        }
    }

    /// The reader still gets what is in the queue.
    func finish(throwing error: (any Error)? = nil) {
        end(error.map { .failure($0) } ?? .success(()), dropsElements: false)
    }

    // MARK: Reader

    func next() async throws -> Element? {
        try await withTaskCancellationHandler {
            while true {
                let found: Result<Element?, any Error>? = state.withLock { state in
                    if !state.elements.isEmpty { return .success(state.elements.removeFirst()) }
                    return state.end.map { $0.map { nil } }
                }
                if let found {
                    state.withLock { $0.elements.count < Self.capacity ? $0.takeWriter() : nil }?.resume()
                    return try found.get()
                }
                await withCheckedContinuation { continuation in
                    let goesOn = state.withLock { state in
                        if !state.elements.isEmpty || state.end != nil { return true }
                        state.reader = continuation
                        return false
                    }
                    if goesOn { continuation.resume() }
                }
            }
        } onCancel: {
            leave()
        }
    }

    /// The reader takes no more.
    func leave() {
        end(.success(()), dropsElements: true)
    }

    private func end(_ end: Result<Void, any Error>, dropsElements: Bool) {
        let (reader, writer, onEnd) = state.withLock { state in
            if dropsElements { state.elements = [] }
            if state.end == nil || dropsElements { state.end = end }
            defer { state.onEnd = nil }
            return (state.takeReader(), state.takeWriter(), state.onEnd)
        }
        reader?.resume()
        writer?.resume()
        onEnd?()
    }

    // MARK: Streams

    /// Also a stream that nobody reads to its end has to close the socket.
    private final class Reader: Sendable {
        let queue: FrameQueue
        init(_ queue: FrameQueue) { self.queue = queue }
        deinit { queue.leave() }
    }

    func throwingStream() -> AsyncThrowingStream<Element, any Error> {
        let reader = Reader(self)
        return AsyncThrowingStream { try await reader.queue.next() }
    }

    /// For a writer that never fails.
    func stream() -> AsyncStream<Element> {
        let reader = Reader(self)
        return AsyncStream { try? await reader.queue.next() }
    }
}

extension AsyncStream where Element == RealtimeEvent {
    /// The same events. `observe` sees each one before the reader does.
    public func observed(_ observe: @escaping @Sendable (RealtimeEvent) -> Void) -> AsyncStream {
        let queue = FrameQueue<RealtimeEvent>()
        let task = Task {
            for await event in self {
                observe(event)
                queue.push(event)
                await queue.room()
            }
            queue.finish()
        }
        queue.setOnEnd { task.cancel() }
        return queue.stream()
    }
}
