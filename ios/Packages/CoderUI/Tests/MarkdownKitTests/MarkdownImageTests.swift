import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MarkdownKit

private let deployment = URL(string: "https://coder.example.com")!

/// A `width` x `height` PNG.
private func png(width: Int, height: Int) -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

@Suite("Markdown image sources (externalImageSources.ts:14-49)")
struct MarkdownImageSourceTests {
    private func source(_ string: String, _ base: URL? = deployment) -> MarkdownImageSource {
        MarkdownImageSource(string, deployment: base)
    }

    @Test("The deployment's origin and relative paths load; other origins, ports and schemes ask first")
    func origins() {
        #expect(source("https://coder.example.com/api/v2/files/a.png") == .deployment(URL(string: "https://coder.example.com/api/v2/files/a.png")!))
        #expect(source("/icon/go.svg") == .deployment(URL(string: "https://coder.example.com/icon/go.svg")!))
        #expect(source("https://img.example.org/a.png") == .external(URL(string: "https://img.example.org/a.png")!, host: "img.example.org"))
        #expect(source("https://coder.example.com:8443/a.png") == .external(URL(string: "https://coder.example.com:8443/a.png")!, host: "coder.example.com"))
        #expect(source("http://coder.example.com/a.png") == .external(URL(string: "http://coder.example.com/a.png")!, host: "coder.example.com"))
    }

    @Test("data: decodes locally; a backslash is external; javascript:, blob: and unparsable sources are blocked")
    func others() {
        #expect(source("data:image/png;base64,AAAA") == .inline("data:image/png;base64,AAAA"))
        #expect(source("/\\evil.example.net/x.png") == .external(URL(string: "//evil.example.net/x.png", relativeTo: deployment)!.absoluteURL, host: "evil.example.net"))
        #expect(source("javascript:alert(1)") == .blocked)
        #expect(source("blob:https://coder.example.com/1") == .blocked)
        #expect(source("ftp://files.example.org/a.png") == .external(URL(string: "ftp://files.example.org/a.png")!, host: "files.example.org"))
        #expect(source("") == .none)
    }

    @Test("Without a deployment, web images ask first and relative paths are blocked")
    func noDeployment() {
        #expect(source("https://coder.example.com/a.png", nil) == .external(URL(string: "https://coder.example.com/a.png")!, host: "coder.example.com"))
        #expect(source("/a.png", nil) == .blocked)
    }

    @Test("The placeholder text follows MarkdownImage.tsx:35, 53-55")
    func placeholders() {
        let external = source("https://img.example.org/a.png")
        #expect(imagePlaceholder(alt: "Diagram", source: external) == "Diagram: external image from img.example.org")
        #expect(imagePlaceholder(alt: "", source: external) == "external image from img.example.org")
        #expect(imagePlaceholder(alt: "x", source: .blocked) == "Blocked image: x")
        #expect(imagePlaceholder(alt: "", source: .blocked) == "Blocked image")
    }
}

@Suite("Paragraphs split around their images")
struct InlineSegmentTests {
    @Test("Text without images stays one run")
    func noImages() {
        let inlines: [MarkdownInline] = [.text("a "), .strong([.text("b")])]
        #expect(inlineSegments(inlines) == [.text(inlines)])
    }

    @Test("An image splits the text; neighbours separated by spaces share a row; links keep their text on both sides")
    func split() {
        let segments = inlineSegments(parseParagraph("See ![a](https://x.org/a.png) ![b](https://x.org/b.png) and [docs ![c](/c.png) here](https://d.org)"))
        #expect(segments == [
            .text([.text("See")]),
            .images([MarkdownImageRef(alt: "a", source: "https://x.org/a.png"), MarkdownImageRef(alt: "b", source: "https://x.org/b.png")]),
            .text([.text("and "), .link(destination: "https://d.org", children: [.text("docs ")])]),
            .images([MarkdownImageRef(alt: "c", source: "/c.png")]),
            .text([.link(destination: "https://d.org", children: [.text(" here")])]),
        ])
    }

    @Test("The text around an image loses the spaces that touched it")
    func trimsNextToImages() {
        let segments = inlineSegments(parseParagraph("The logo ![logo](/logo.png) and so does this inline one"))
        #expect(segments == [
            .text([.text("The logo")]),
            .images([MarkdownImageRef(alt: "logo", source: "/logo.png")]),
            .text([.text("and so does this inline one")]),
        ])
    }

    @Test("Images in list items, quotes and table cells reach the same split")
    func nested() {
        let blocks = parseMarkdown("- ![a](/a.png)\n\n> ![b](/b.png)\n\n| x |\n| - |\n| ![c](/c.png) |\n")
        guard case .list(_, _, let items) = blocks[0], case .paragraph(let item) = items[0].blocks[0],
              case .quote(let quote) = blocks[1], case .paragraph(let quoted) = quote[0],
              case .table(let table) = blocks[2]
        else { Issue.record("unexpected blocks"); return }
        #expect(inlineSegments(item) == [.images([MarkdownImageRef(alt: "a", source: "/a.png")])])
        #expect(inlineSegments(quoted) == [.images([MarkdownImageRef(alt: "b", source: "/b.png")])])
        #expect(inlineSegments(table.rows[0][0]) == [.images([MarkdownImageRef(alt: "c", source: "/c.png")])])
    }

    private func parseParagraph(_ source: String) -> [MarkdownInline] {
        guard case .paragraph(let inlines) = parseMarkdown(source).first else { return [] }
        return inlines
    }
}

@MainActor
@Suite("The conversation's image store")
struct MarkdownImageStoreTests {
    @Test("Consent is per message and source, for the visit")
    func consent() {
        let store = MarkdownImageStore(deployment: deployment) { _ in Data() }
        #expect(!store.isConsented(scope: "1", source: "https://x.org/a.png"))
        store.consent(scope: "1", source: "https://x.org/a.png")
        #expect(store.isConsented(scope: "1", source: "https://x.org/a.png"))
        #expect(!store.isConsented(scope: "2", source: "https://x.org/a.png"))
        #expect(!store.isConsented(scope: "1", source: "https://x.org/b.png"))
    }

    @Test("A load fetches once and keeps the image at its natural size")
    func load() async throws {
        let calls = Counter()
        let image = png(width: 640, height: 320)
        let store = MarkdownImageStore(deployment: deployment) { request in
            calls.increment()
            guard case .external = request else { throw CancellationError() }
            return image
        }
        let source = MarkdownImageSource("https://x.org/a.png", deployment: deployment)
        await store.load(source)
        await store.load(source)
        guard case .loaded(let loaded) = store.phase(source) else { Issue.record("not loaded"); return }
        #expect(loaded.size == CGSize(width: 640, height: 320))
        #expect(calls.value == 1)
    }

    @Test("SVG, HTML, a failed fetch and an oversized data: URL fail")
    func failures() async throws {
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"/>"#.utf8)
        let store = MarkdownImageStore(deployment: deployment, byteLimit: 64) { request in
            guard case .deployment(let url) = request else { throw CancellationError() }
            return url.lastPathComponent == "a.svg" ? svg : Data("<html></html>".utf8)
        }
        for string in ["/a.svg", "/page.html", "https://x.org/fails.png", "data:image/png;base64," + png(width: 40, height: 40).base64EncodedString()] {
            let source = MarkdownImageSource(string, deployment: deployment)
            await store.load(source)
            #expect(store.phase(source) == .failed, "\(string)")
        }
    }

    @Test("A data: URL within the limit decodes without a fetch")
    func dataURL() async {
        let store = MarkdownImageStore(deployment: deployment) { _ in throw CancellationError() }
        let source = MarkdownImageSource("data:image/png;base64," + png(width: 8, height: 4).base64EncodedString(), deployment: deployment)
        await store.load(source)
        guard case .loaded(let loaded) = store.phase(source) else { Issue.record("not loaded"); return }
        #expect(loaded.size == CGSize(width: 8, height: 4))
    }

    @Test("Large images decode at most 2048 pixels on the long side but keep their size")
    func downsample() {
        let loaded = MarkdownLoadedImage.decode(png(width: 4096, height: 1024))
        #expect(loaded?.size == CGSize(width: 4096, height: 1024))
        #expect(loaded?.image.width == 2048)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
