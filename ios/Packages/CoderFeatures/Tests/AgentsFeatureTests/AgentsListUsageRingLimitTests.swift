import Testing
@testable import AgentsFeature

@Suite("Agents list usage ring limit")
struct AgentsListUsageRingLimitTests {
    @Test("Normal compact list shows two rings")
    func normal() {
        #expect(AgentsListView.ringLimit(showsTitle: false, isConnected: true, sharesBarRow: false) == 2)
    }

    @Test("Shown title hides the rings")
    func titleShown() {
        #expect(AgentsListView.ringLimit(showsTitle: true, isConnected: true, sharesBarRow: false) == 0)
    }

    @Test("Disconnected list hides the rings")
    func notConnected() {
        #expect(AgentsListView.ringLimit(showsTitle: false, isConnected: false, sharesBarRow: false) == 0)
    }

    @Test("Shared bar row shows one ring")
    func sharedRow() {
        #expect(AgentsListView.ringLimit(showsTitle: false, isConnected: true, sharesBarRow: true) == 1)
    }

    @Test("Shown title wins over a shared bar row")
    func sharedRowAndTitleShown() {
        #expect(AgentsListView.ringLimit(showsTitle: true, isConnected: true, sharesBarRow: true) == 0)
    }
}
