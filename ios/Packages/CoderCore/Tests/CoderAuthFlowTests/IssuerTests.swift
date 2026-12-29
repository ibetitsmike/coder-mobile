@testable import CoderAuth
import Foundation
import Testing

@Suite("The issuer in the callback (RFC 9207)")
struct IssuerTests {
    private func code(_ issuer: String?) throws -> String {
        let pending = PendingAuthorization(registration: sampleRegistration, state: "s")
        var callback = URLComponents(string: "coder-ios://oauth2/callback?code=abc&state=s")!
        if let issuer { callback.queryItems?.append(URLQueryItem(name: "iss", value: issuer)) }
        return try pending.code(from: callback.url!)
    }

    @Test(arguments: [nil, "http://127.0.0.1:3000", "http://127.0.0.1:3000/"])
    func theSameDeploymentOrNoneIsAccepted(issuer: String?) throws {
        #expect(try code(issuer) == "abc")
    }

    @Test(arguments: ["https://coder.example.com", "", "not a url"])
    func anotherOneIsRefused(issuer: String) {
        #expect(throws: AuthFailure.invalidCallback) { try code(issuer) }
    }
}
