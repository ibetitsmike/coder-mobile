import CoderModels
import Testing

@Suite("Clamped numbers")
struct ClampedNumbersTests {
    @Test("Rounded values stay within the Int range")
    func clampingRounded() {
        #expect(Int(clampingRounded: 1.5) == 2)
        #expect(Int(clampingRounded: -1.5) == -2)
        #expect(Int(clampingRounded: .nan) == 0)
        #expect(Int(clampingRounded: .infinity) == Int.max)
        #expect(Int(clampingRounded: -1e300) == Int.min)
        #expect(Int(clampingRounded: 1e300) == Int.max)
        #expect(Int(clampingRounded: Double(Int.max)) == Int.max)
    }
}
