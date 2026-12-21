import CoderModels
import Foundation
import Testing
@testable import MarkdownKit

@Suite("Local links forward to the workspace port")
struct MarkdownPortForwardTests {
    let host = PortForwardHost(
        wildcardHostname: "*.apps.example.com",
        scheme: "https",
        agentName: "main",
        workspaceName: "dev",
        ownerName: "jordan"
    )

    /// The paragraph's linked runs as (text, destination).
    private func links(_ source: String, portForward: PortForwardHost?) -> [(String, String)] {
        guard case .paragraph(let inlines)? = parseMarkdown(source).first else { return [] }
        var context = InlineContext()
        context.portForward = portForward
        let rendered = render(inlines, context: context, size: 16)
        return rendered.runs.compactMap { run in
            run.link.map { (String(rendered[run.range].characters), $0.absoluteString) }
        }
    }

    @Test("Only the destination changes; the text stays as typed")
    func rewritten() {
        let source = "Open http://localhost:3000/app, [the API](http://127.0.0.1:5000/api?q=1#top) or https://coder.com/docs."
        let result = links(source, portForward: host)
        #expect(result.map(\.0) == ["http://localhost:3000/app", "the API", "https://coder.com/docs"])
        #expect(result.map(\.1) == [
            "https://3000--main--dev--jordan.apps.example.com/app",
            "https://5000--main--dev--jordan.apps.example.com/api?q=1",
            "https://coder.com/docs",
        ])
    }

    @Test("Without a workspace, local links stay as written")
    func unchanged() {
        let result = links("Open http://localhost:3000/app", portForward: nil)
        #expect(result.map(\.1) == ["http://localhost:3000/app"])
    }

    @Test("An inline image placeholder names the forwarded host")
    func image() {
        var context = InlineContext()
        context.portForward = host
        let rendered = render([.image(alt: "shot", source: "http://localhost:8080/a.png")], context: context, size: 16)
        #expect(String(rendered.characters).contains("8080--main--dev--jordan.apps.example.com"))
    }
}
