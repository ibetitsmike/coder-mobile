@testable import OnboardingFeature
import Testing

@Suite("Onboarding split layout path (screen 28)")
struct OnboardingSplitPathTests {
    typealias Route = OnboardingFlowModel.Route

    @Test("02 is the root, so the model's 02 entry is dropped")
    func dropsURLEntry() {
        #expect(Route.brandedPath([], startsAtURL: false) == [])
        #expect(Route.brandedPath([.deploymentURL], startsAtURL: false) == [])
        #expect(Route.brandedPath([.deploymentURL, .found], startsAtURL: false) == [.found])
        #expect(Route.brandedPath([.found], startsAtURL: true) == [.found])
    }

    @Test("Stack changes map back so folding keeps Back to 02")
    func mapsBack() {
        #expect(Route.modelPath(branded: [], startsAtURL: false) == [.deploymentURL])
        #expect(Route.modelPath(branded: [.found, .ready], startsAtURL: false) == [.deploymentURL, .found, .ready])
        #expect(Route.modelPath(branded: [.found], startsAtURL: true) == [.found])
    }
}
