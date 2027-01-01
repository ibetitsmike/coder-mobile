import Foundation
import Testing
@testable import CoderApp

@MainActor
@Suite("TestFlight feedback")
struct TestFlightFeedbackTests {
    @Test func onlyATestFlightBuildOffersIt() {
        #expect(TestFlightFeedback.isOffered(environment: .sandbox, hasProfile: false))
        #expect(!TestFlightFeedback.isOffered(environment: .sandbox, hasProfile: true))
        #expect(!TestFlightFeedback.isOffered(environment: .production, hasProfile: false))
        #expect(!TestFlightFeedback.isOffered(environment: .xcode, hasProfile: false))
    }

    @Test(arguments: [true, false]) func theWebPageOpensOnlyWithoutTestFlight(hasTestFlight: Bool) async {
        var opened: [String?] = []
        await TestFlightFeedback.open { url in
            opened.append(url.scheme)
            return hasTestFlight
        }
        #expect(opened == (hasTestFlight ? ["itms-beta"] : ["itms-beta", "https"]))
    }
}
