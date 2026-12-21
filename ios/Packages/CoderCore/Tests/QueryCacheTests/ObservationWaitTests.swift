import Observation
import QueryCache
import Testing

@MainActor
@Observable
private final class Flag {
    var isSet = false
}

@MainActor
@Suite("waitUntil", .timeLimit(.minutes(1)))
struct ObservationWaitTests {
    @Test("Returns once an observed value flips after the wait started")
    func flip() async {
        let flag = Flag()
        var checks = 0
        let wait = Task { await waitUntil { checks += 1; return flag.isSet } }
        while checks < 2 { await Task.yield() }
        flag.isSet = true
        await wait.value
        #expect(checks == 3)
    }

    @Test("Returns when the waiting task is cancelled")
    func cancel() async {
        let flag = Flag()
        let wait = Task { await waitUntil { flag.isSet } }
        for _ in 0..<5 { await Task.yield() }
        wait.cancel()
        await wait.value
        #expect(!flag.isSet)
    }

    @Test("A change and a cancel in the same turn resume the wait once")
    func changeThenCancel() async {
        let flag = Flag()
        let wait = Task { await waitUntil { flag.isSet } }
        for _ in 0..<5 { await Task.yield() }
        flag.isSet = true
        wait.cancel()
        await wait.value
    }

    @Test("A cancel that lands before the continuation is armed still resumes it")
    func cancelBeforeArm() async {
        var checks = 0
        let wait = Task {
            await waitUntil {
                checks += 1
                // Cancelling here makes the cancellation handler fire before
                // the wait arms its continuation.
                withUnsafeCurrentTask { $0?.cancel() }
                return false
            }
        }
        await wait.value
        #expect(checks == 2)
    }
}
