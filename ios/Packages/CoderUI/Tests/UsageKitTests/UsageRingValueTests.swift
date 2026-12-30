import Testing
@testable import UsageKit

private func ring(_ title: String, percent: Double) -> UsageSection {
    UsageSection(
        id: title, title: title, icon: "circle", percent: percent, showsProgress: true,
        severity: .normal, hoverLabel: "", detail: "", isExceeded: false,
        notice: nil, secondaryDetail: nil, help: nil
    )
}

@Suite("Usage ring accessibility values")
struct UsageRingValueTests {
    @Test("One ring keeps the percent value")
    func oneRing() {
        #expect([ring("AI spend", percent: 37)].ringsValue == "37%")
    }

    @Test("Two rings name each section")
    func twoRings() {
        let sections = [ring("AI spend", percent: 37), ring("Workspace quota", percent: 60)]
        #expect(sections.ringsValue == "AI spend 37%, Workspace quota 60%")
    }
}
