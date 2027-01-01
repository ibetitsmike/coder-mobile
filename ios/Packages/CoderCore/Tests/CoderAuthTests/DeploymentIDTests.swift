import CoderAuth
import Foundation
import Testing

@Suite struct DeploymentIDTests {
    private func deployment(_ address: String) throws -> DeploymentID {
        let url = try #require(URL(string: address))
        return try #require(DeploymentID(baseURL: url))
    }

    @Test func aDeploymentShowsItsHostAndAnyPortThatIsNotTheDefault() throws {
        #expect(try deployment("https://Coder.Example.com/workspaces").displayHost == "coder.example.com")
        #expect(try deployment("http://coder.example.com:3000").displayHost == "coder.example.com:3000")
    }

    @Test func theDemoShowsItsNameInsteadOfAHostNobodyKnows() throws {
        #expect(DeploymentID.demo.displayHost == "Coder Demo")
        #expect(DeploymentID(baseURL: DeploymentID.demo.baseURL) == .demo)
        // A deployment that only resembles it is shown as it is.
        #expect(try deployment("https://demo.coder.invalid:8443").displayHost == "demo.coder.invalid:8443")
    }

    @Test(arguments: ["https://c\u{043E}der.example.com", "https://c%D0%BEder.example.com", "https://xn--cder-55d.example.com"])
    func aNameInAnotherScriptIsOneDeploymentAndShowsAsItIsLookedUp(address: String) throws {
        #expect(try deployment(address).rawValue == "https://xn--cder-55d.example.com")
        #expect(try deployment(address).displayHost == "xn--cder-55d.example.com")
    }
}
