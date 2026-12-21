import CoderModels
import Testing

/// `humanDurationShort` (`utils/time.ts:97-105`).
@Suite("Human duration")
struct HumanDurationTests {
    @Test("humanDurationShort keeps the two largest units, rounded")
    func humanDuration() {
        #expect(humanDurationShort(0) == "0s")
        #expect(humanDurationShort(45) == "45s")
        #expect(humanDurationShort(65) == "1m 5s")
        #expect(humanDurationShort(59.6) == "1m")
        #expect(humanDurationShort(89.5) == "1m 30s")
        #expect(humanDurationShort(345) == "5m 45s")
        #expect(humanDurationShort(3605) == "1h")
        #expect(humanDurationShort(3630) == "1h 1m")
        #expect(humanDurationShort(7620) == "2h 7m")
    }
}
