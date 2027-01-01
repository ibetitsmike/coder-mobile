import CoderModels
import Foundation
import Testing
@testable import MarkdownKit

@Suite("Links whose text names another address ask first")
struct MarkdownLinkQuestionTests {
    private let destination = URL(string: "https://example.org/x")!

    private func asks(_ label: String, _ destination: URL? = nil, known: Set<String> = []) -> Bool {
        isMisleadingLabel(label, destination: destination ?? self.destination, knownHosts: known)
    }

    @Test(arguments: [
        "README.md", "main.rs", "setup.py", "install.sh", "Node.js", "ASP.NET", "v1.2.3", "1.2.3.4", "React.memo",
        "asyncio.gather", "Object.is", "docs/index.html", "config.in", "the docs", "", "README.md.", "(main.rs)",
        "https://example.org.", "https://example.org", "www.example.org", "example.org/other", "me@github.com",
        "\u{1F468}\u{200D}\u{1F469}", "\u{0645}\u{06CC}\u{200C}\u{062E}\u{0648}\u{0627}\u{0647}\u{0645}",
    ])
    func ordinary(label: String) { #expect(!asks(label)) }

    @Test(arguments: [
        "github.com", "GitHub.com", "(github.com)", "https://github.com/a", "see www.github.com", "docs.example.org",
        "github.com/a?b#c", "github.com:443", "https://name@github.com", "https://name@example.org", "https://",
        "HTTP://name@example.org", "\u{FEFF}docs", "the \u{202E}docs", "ad\u{200D}min", "ad\u{200C}min",
        "git\u{200C}hub.com", "exam\u{200C}ple.org", "https://example.org and https://github.com",
    ])
    func misleading(label: String) { #expect(asks(label)) }

    @Test func aSignedInHostCountsAsADomain() throws {
        let known: Set = ["coder.internal"]
        #expect(asks("coder.internal", known: known))
        #expect(asks("Coder.Internal", known: known))
        #expect(!asks("coder.internal"))
        #expect(!asks("coder.internal", URL(string: "https://www.coder.internal/x"), known: known))
        #expect(!asks("coder", known: ["coder"]))
        #expect(!asks("README.md", known: known))
    }

    @Test func theRenderedLinkAsksWithItsRealAddress() throws {
        #expect(links("[**github.com**](https://example.org/x?a=1&b=%20c)").map(AskedLink.destination) == [URL(string: "https://example.org/x?a=1&b=%20c")])
        #expect(links("[docs](https://example.org/x)") == [destination])
        #expect(links("https://example.org/x") == [destination])
        #expect(links("[docs](https://name@example.org/x)").isEmpty)
    }

    @Test func aLocalAddressIsComparedBeforeItIsForwarded() throws {
        let host = PortForwardHost(
            wildcardHostname: "*.apps.example.com", scheme: "https", agentName: "main", workspaceName: "dev", ownerName: "jordan"
        )
        #expect(links("[http://localhost:3000](http://localhost:3000/a)", host).allSatisfy { AskedLink.destination(of: $0) == nil })
        let asked = try #require(links("[github.com](http://localhost:3000/a)", host).first)
        #expect(AskedLink.destination(of: asked)?.host()?.hasSuffix(".apps.example.com") == true)
    }

    private func links(_ source: String, _ host: PortForwardHost? = nil) -> [URL] {
        guard case .paragraph(let inlines)? = parseMarkdown(source).first else { return [] }
        var context = InlineContext()
        context.portForward = host
        return render(inlines, context: context, size: 16).runs.compactMap(\.link)
    }
}
