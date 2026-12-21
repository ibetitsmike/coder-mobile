import Foundation
import Testing
@testable import MarkdownKit

@Suite("Path links resolve against the link base")
struct MarkdownLinkBaseTests {
    private func links(_ source: String, base: URL?, repository: URL? = nil) -> [String] {
        guard case .paragraph(let inlines)? = parseMarkdown(source).first else { return [] }
        var context = InlineContext()
        context.linkBase = base
        context.repository = repository
        let rendered = render(inlines, context: context, size: 16)
        return rendered.runs.compactMap { $0.link?.absoluteString }
    }

    @Test func aPathLinksToTheDeployment() {
        let source = "See the [build logs](/@demo/dev/builds/4) or [the docs](https://coder.com/docs)."
        #expect(links(source, base: URL(string: "https://coder.example.com")) == [
            "https://coder.example.com/@demo/dev/builds/4", "https://coder.com/docs",
        ])
    }

    @Test func repositoryReferencesRespectExplicitLinksAndInlineCode() {
        let source = "See #42 in `abc123456` or [#9](https://example.com/docs). Not 1234567, defaced or [#8](javascript:void)."
        #expect(links(source, base: nil) == ["https://example.com/docs"])
        #expect(links(source, base: nil, repository: URL(string: "https://github.com/demo/repo")) == [
            "https://github.com/demo/repo/pull/42", "https://github.com/demo/repo/commit/abc123456", "https://example.com/docs",
        ])
    }

    @Test func withoutABaseAPathStaysText() {
        #expect(links("See the [build logs](/@demo/dev/builds/4).", base: nil) == [])
        // A scheme-relative link is not a path on the deployment.
        #expect(links("[x](//evil.example.com/a)", base: URL(string: "https://coder.example.com")) == [])
    }
}
