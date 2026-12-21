import CoderModels
import CoderTestSupport
import Foundation
import Testing

/// The cases of `site/src/utils/portForward.test.ts`, whose page runs on
/// `http:`.
@Suite("Port forward host")
struct PortForwardHostTests {
    let host = PortForwardHost(
        wildcardHostname: "*.proxy-host.tld",
        scheme: "http",
        agentName: "my-agent",
        workspaceName: "my-workspace",
        ownerName: "my-username"
    )

    @Test("A port's URL gets the s suffix for HTTPS")
    func portURL() {
        #expect(host.url(port: 12345, https: true)?.absoluteString == "http://12345s--my-agent--my-workspace--my-username.proxy-host.tld/")
        #expect(host.url(port: 12345)?.absoluteString == "http://12345--my-agent--my-workspace--my-username.proxy-host.tld/")
    }

    @Test(
        "Local links lead to the forwarded port",
        arguments: [
            ("http://localhost:3000/path", "http://3000--my-agent--my-workspace--my-username.proxy-host.tld/path"),
            ("https://localhost:8443/path", "http://8443s--my-agent--my-workspace--my-username.proxy-host.tld/path"),
            ("http://localhost/path", "http://80--my-agent--my-workspace--my-username.proxy-host.tld/path"),
            ("https://localhost/path", "http://443s--my-agent--my-workspace--my-username.proxy-host.tld/path"),
            ("http://127.0.0.1:5000/api", "http://5000--my-agent--my-workspace--my-username.proxy-host.tld/api"),
            ("http://0.0.0.0:8080/", "http://8080--my-agent--my-workspace--my-username.proxy-host.tld/"),
            ("http://localhost:3000/path?key=value", "http://3000--my-agent--my-workspace--my-username.proxy-host.tld/path?key=value"),
            // Beyond the web's cases: what `new URL` and the setters do.
            ("https://localhost", "http://443s--my-agent--my-workspace--my-username.proxy-host.tld/"),
            ("http://localhost:3000/a?b=1&c=%20#top", "http://3000--my-agent--my-workspace--my-username.proxy-host.tld/a?b=1&c=%20"),
            ("http://user:secret@localhost:3000/x", "http://3000--my-agent--my-workspace--my-username.proxy-host.tld/x"),
            ("http://localhost:3000/path?", "http://3000--my-agent--my-workspace--my-username.proxy-host.tld/path"),
            ("HTTP://LocalHost:3000/Path", "http://3000--my-agent--my-workspace--my-username.proxy-host.tld/Path"),
            ("http://localhost:3000/a%20b", "http://3000--my-agent--my-workspace--my-username.proxy-host.tld/a%20b"),
        ]
    )
    func rewrites(link: String, expected: String) {
        #expect(host.rewritingLocalhost(link) == expected)
    }

    @Test(
        "Other links stay as they are",
        arguments: [
            "https://example.com/page",
            "not-a-url",
            "localhost:3000",
            "/relative/path",
            "mailto:me@localhost",
            "http://localhost:abc/",
            "http://192.168.1.5:3000/",
            "http://localhost.example.com/",
        ]
    )
    func unchanged(link: String) {
        #expect(host.rewritingLocalhost(link) == link)
    }

    @Test("The deployment's scheme and the region's wildcard host build the host")
    func fromWorkspace() throws {
        let workspace = try Fixture.decode(Workspace.self, "workspace-detail", "captured-local")
        let agent = try #require(workspace.latestBuild.resources.flatMap { $0.agents ?? [] }.first)
        let region = Region(id: "r", name: "primary", displayName: "Default", healthy: true, pathAppURL: "", wildcardHostname: "*.apps.example.com")
        let deployment = try #require(URL(string: "https://coder.example.com"))
        let forwarded = try #require(PortForwardHost(agent: agent, workspace: workspace, deployment: deployment, region: region))
        #expect(forwarded == PortForwardHost(
            wildcardHostname: "*.apps.example.com",
            scheme: "https",
            agentName: agent.name,
            workspaceName: workspace.name,
            ownerName: workspace.ownerName
        ))
        var empty = region
        empty.wildcardHostname = ""
        #expect(PortForwardHost(agent: agent, workspace: workspace, deployment: deployment, region: empty) == nil)
        #expect(PortForwardHost(agent: agent, workspace: workspace, deployment: deployment, region: nil) == nil)
    }
}
