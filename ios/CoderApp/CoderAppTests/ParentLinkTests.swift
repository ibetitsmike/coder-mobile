import Testing
@testable import CoderApp

@Suite("A sub-agent's parent link (DECISIONS P22)")
struct ParentLinkTests {
    typealias Route = SignedInShell.AgentsRoute

    private func openingParent(in path: [Route]) -> [Route] {
        var place = ShellPlace()
        place.agents = path
        place.openChat("parent", in: \.agents)
        return place.agents
    }

    @Test(arguments: [
        [Route.chat("parent"), .chat("child")],
        [Route.chat("parent"), .chat("other"), .chat("child")],
    ])
    func returnsToTheParentThatIsOpen(path: [Route]) {
        #expect(openingParent(in: path) == [.chat("parent")])
    }

    @Test(arguments: [
        [Route.chat("child")],
        [Route.chat("other"), .chat("child")],
    ])
    func opensTheParentOnTopOtherwise(path: [Route]) {
        #expect(openingParent(in: path) == path + [.chat("parent")])
    }
}
