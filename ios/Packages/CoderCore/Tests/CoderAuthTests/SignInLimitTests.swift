import CoderAPI
import CoderTestSupport
import Foundation
import Testing
@testable import CoderAuth

struct SignInLimitTests {
    @Test(arguments: [0, 1])
    func aLongAnswerBeforeTheSignInIsNotCoder(over: Int) async throws {
        let transport = StubTransport()
        let info = Data(#"{"version":"v2.99.0"}"#.utf8)
        transport.on("GET", "/api/v2/buildinfo") { _ in
            (200, info + Data(repeating: 32, count: ResponseLimit.signIn - info.count + over))
        }
        let http = OAuth2HTTP(transport: transport)
        let request = API.getBuildInfo().urlRequest(baseURL: URL(string: "https://one.test")!)
        if over == 0 {
            #expect(try await http.send(request).0.count == ResponseLimit.signIn)
        } else {
            await #expect(throws: AuthFailure.notCoder) { try await http.send(request) }
        }
    }
}
