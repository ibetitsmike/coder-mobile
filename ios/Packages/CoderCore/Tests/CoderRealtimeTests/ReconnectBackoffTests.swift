import CoderRealtime
import Foundation
import Testing

@Suite("ReconnectBackoff (reconnectingWebSocket.ts:33-46, :152-202)")
struct ReconnectBackoffTests {
    private let backoff = ReconnectBackoff()

    @Test("Nominal schedule at unitRandom 0.5: 1s, 2s, 4s, 8s, then capped at 10s")
    func nominalSchedule() {
        let expected: [Int] = [1000, 2000, 4000, 8000, 10000, 10000, 10000]
        for (index, delay) in expected.enumerated() {
            #expect(backoff.delayMilliseconds(attempt: index + 1, unitRandom: 0.5) == delay)
        }
    }

    @Test("unitRandom 0 applies the full negative jitter to attempt 1: 700 ms")
    func negativeJitter() {
        #expect(backoff.delayMilliseconds(attempt: 1, unitRandom: 0) == 700)
    }

    @Test("unitRandom 1 applies the full positive jitter to attempt 1: 1300 ms")
    func positiveJitter() {
        #expect(backoff.delayMilliseconds(attempt: 1, unitRandom: 1) == 1300)
    }

    @Test("The cap holds even with full positive jitter")
    func capWithJitter() {
        #expect(backoff.delayMilliseconds(attempt: 5, unitRandom: 1) == 10000)
        #expect(backoff.delayMilliseconds(attempt: 6, unitRandom: 1) == 10000)
    }
}