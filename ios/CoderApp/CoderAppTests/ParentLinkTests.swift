import Testing
@testable import CoderApp

@Suite("A sub-agent's parent link (DECISIONS P22)")
struct ParentLinkTests {
    typealias Route = SignedInShell.AgentsRoute

    @Test func returnsToTheParentThatOpenedTheChat() {
        let path: [Route] = [.chat("parent"), .chat("child")]
        #expect(Route.openingParent("parent", in: path) == [.chat("parent")])
    }

    @Test(arguments: [
        [Route.chat("child")],
        [Route.chat("other"), .chat("child")],
        [Route.chat("parent"), .chat("other"), .chat("child")],
    ])
    func opensTheParentOnTopOtherwise(path: [Route]) {
        #expect(Route.openingParent("parent", in: path) == path + [.chat("parent")])
    }
}
