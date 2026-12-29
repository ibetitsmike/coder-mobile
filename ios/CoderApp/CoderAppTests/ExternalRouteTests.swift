import Foundation
import Testing
@testable import CoderApp

struct ExternalRouteTests {
    @Test(arguments: ["chat", "workspace"])
    func aLinkOpensOnlyWithAUUID(host: String) throws {
        let id = "4f7d1c1e-6a53-4b3a-9f0e-0d6a4c0f2b11"
        let route = ExternalRoute(url: try #require(URL(string: "coder-ios://\(host)/\(id)")))
        #expect(route == (host == "chat" ? .chat(id: id, voiceMode: false) : .workspace(id: id)))
        for bad in ["..%2F..%2Fx", "a%3Fb", "a%23b", "..", "me", "\(id)%2F..", ""] {
            #expect(ExternalRoute(url: try #require(URL(string: "coder-ios://\(host)/\(bad)"))) == nil)
        }
    }
}
