@testable import DesignKit
import Foundation
import Testing

/// The shimmer band sweeps on the media clock, so every running label is in
/// phase (`Shimmer.tsx:31-54`).
@Suite("Shimmer band")
struct ShimmerTests {
    @Test("A sweep starts on a whole 2 s period of media time and crosses from a quarter before the text to a quarter after it")
    func sweepFollowsTheClock() {
        #expect(ShimmerBand.phaseStart(mediaTime: 1235.9) == 1234)
        #expect(ShimmerBand.phaseStart(mediaTime: 6) == 6)
        #expect(ShimmerBand.phaseStart(mediaTime: 1.9) == 0)
        let centers = ShimmerBand.centers(width: 200)
        #expect(centers.from == -50)
        #expect(centers.to == 250)
    }
}
