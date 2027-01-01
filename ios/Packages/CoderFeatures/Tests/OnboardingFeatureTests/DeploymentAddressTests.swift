import Testing
@testable import OnboardingFeature

@Suite("Deployment URL parsing (docs/10 screen 02)")
struct DeploymentAddressTests {
    @Test(arguments: [
        ("coder.example.com", "https://coder.example.com"),
        ("  Coder.Example.com/ ", "https://coder.example.com"),
        ("https://coder.example.com/agents/123?x=1#y", "https://coder.example.com"),
        ("coder.example.com:8443/path", "https://coder.example.com:8443"),
        ("http://127.0.0.1:3000", "http://127.0.0.1:3000"),
        ("localhost:3000", "https://localhost:3000"),
        ("HTTP://dev.example.com", "http://dev.example.com"),
        ("[::1]:3000", "https://[::1]:3000"),
        // Another script shows as the name that is looked up, also when it was pasted that way.
        ("c\u{043E}der.example.com", "https://xn--cder-55d.example.com"),
        ("https://c%D0%BEder.example.com", "https://xn--cder-55d.example.com"),
        ("https://xn--cder-55d.example.com", "https://xn--cder-55d.example.com"),
        ("\u{FF43}oder.example.com", "https://coder.example.com"),
    ])
    func accepts(input: String, expected: String) throws {
        let address = try #require(DeploymentAddress(input))
        #expect(address.baseURL.absoluteString == expected)
        #expect(expected.hasSuffix(address.displayHost))
    }

    @Test(arguments: ["", "   ", "coder", "ftp://coder.example.com", "coder..", "has space.com", ".example.com", "a%2Fb.example.com", "a%40b.example.com", "%zz.example.com"])
    func rejects(input: String) {
        #expect(DeploymentAddress(input) == nil)
    }

    @Test func insecureOnlyWhenTyped() throws {
        #expect(try #require(DeploymentAddress("coder.example.com")).isInsecure == false)
        #expect(try #require(DeploymentAddress("http://coder.example.com")).isInsecure)
    }
}
