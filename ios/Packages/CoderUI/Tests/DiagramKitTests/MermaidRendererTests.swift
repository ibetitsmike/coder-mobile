#if canImport(UIKit)
import Foundation
import Network
import Testing
import UIKit
@testable import DiagramKit

@MainActor
@Suite(.serialized)
struct MermaidRendererTests {
    nonisolated static let flowchart = """
    flowchart LR
      A[Start] --> B{Is it?}
      B -->|Yes| C[OK]
      B -->|No| D[Retry]
    """

    nonisolated static let sequence = """
    sequenceDiagram
      Alice->>Bob: Hello Bob
      Bob-->>Alice: Hi Alice
    """

    private func diagram(_ outcome: MermaidOutcome, sourceLocation: SourceLocation = #_sourceLocation) throws -> MermaidDiagram {
        guard case .rendered(let diagram) = outcome else {
            Issue.record("expected a diagram, got \(outcome)", sourceLocation: sourceLocation)
            throw CancellationError()
        }
        return diagram
    }

    @Test(arguments: [flowchart, sequence])
    func rendersAnImageWithPixels(source: String) async throws {
        let renderer = patientRenderer()
        let diagram = try diagram(await renderer.render(source, scale: 2, isDark: true))
        #expect(diagram.svg.hasPrefix("<svg"))
        #expect(diagram.size.width > 0 && diagram.size.height > 0)
        #expect(diagram.image.size.width == diagram.size.width)
        #expect(paintedPixels(diagram.image) > 500)
    }

    @Test func eachThemeHasItsOwnImage() async throws {
        let renderer = patientRenderer()
        let dark = try diagram(await renderer.render(Self.flowchart, scale: 2, isDark: true))
        #expect(renderer.cached(Self.flowchart, scale: 2, isDark: false) == nil)
        let light = try diagram(await renderer.render(Self.flowchart, scale: 2, isDark: false))
        #expect(light.svg != dark.svg)
    }

    nonisolated static let corpus: [(String, String)] = [
        ("classDiagram\n  class Chat {\n    +String title\n    +send()\n  }\n  Chat <|-- Subagent", "classDiagram"),
        ("stateDiagram-v2\n  [*] --> running\n  running --> waiting\n  waiting --> [*]", "stateDiagram"),
        ("gantt\n  title Release\n  dateFormat YYYY-MM-DD\n  section Build\n  Compile :a1, 2026-01-01, 3d\n  Test :after a1, 2d", "gantt"),
        ("pie title Languages\n  \"Go\" : 60\n  \"TypeScript\" : 40", "pie"),
        ("erDiagram\n  USER ||--o{ CHAT : owns\n  CHAT ||--|{ MESSAGE : holds", "er"),
        ("journey\n  title Deploy\n  section Ship\n    Push: 5: Dev\n    Wait for CI: 2: Dev", "journey"),
    ]

    @Test(arguments: corpus)
    func rendersEachDiagramType(source: String, type: String) async throws {
        let renderer = patientRenderer()
        let diagram = try diagram(await renderer.render(source, scale: 2, isDark: true))
        #expect(diagram.type == type)
        #expect(paintedPixels(diagram.image) > 500)
    }

    @Test func rejectsImageNodes() async {
        let renderer = patientRenderer()
        let outcome = await renderer.render("flowchart TD\n  A@{ img: \"https://example.com/a.png\", label: \"x\" }", scale: 2, isDark: true)
        #expect(outcome == .failed("Image nodes are not supported in chat diagrams."))
    }

    @Test func reportsMermaidsSyntaxError() async {
        let renderer = patientRenderer()
        guard case .failed(let message) = await renderer.render("flowchart LR\n  A -->", scale: 2, isDark: true) else {
            Issue.record("expected an error")
            return
        }
        #expect(message.contains("Parse error"))
    }

    @Test func readsAccessibleTitleAndDescription() async throws {
        let renderer = patientRenderer()
        let source = "flowchart LR\n  accTitle: Build flow\n  accDescr: How a build runs\n  A --> B"
        let diagram = try diagram(await renderer.render(source, scale: 2, isDark: true))
        #expect(diagram.title == "Build flow")
        #expect(diagram.summary == "How a build runs")
        #expect(diagram.type == "flowchart-v2")
    }

    @Test func directivesCannotLoosenSecurity() async throws {
        let renderer = patientRenderer()
        let source = """
        %%{init: {"securityLevel": "loose", "htmlLabels": true, "flowchart": {"htmlLabels": true}, "themeCSS": "svg { background: url(https://example.com/x) }"}}%%
        flowchart LR
          A["<img src=x onerror=alert(1)>label"] --> B
          click A href "javascript:alert(1)"
          click B "https://example.com"
        """
        let diagram = try diagram(await renderer.render(source, scale: 2, isDark: true))
        for tag in ["<a", "<img", "<image", "<script", "<use", "<foreignObject", "<iframe"] {
            #expect(!diagram.svg.contains(tag), "\(tag)")
        }
        #expect(!diagram.svg.contains("javascript:"))
        #expect(!diagram.svg.contains("example.com/x"))
    }

    @Test func cachesBySource() async throws {
        let renderer = patientRenderer()
        let first = try diagram(await renderer.render(Self.flowchart, scale: 2, isDark: true))
        #expect(renderer.cached(Self.flowchart, scale: 2, isDark: true) == .rendered(first))
        #expect(await renderer.render(Self.flowchart, scale: 2, isDark: true) == .rendered(first))
    }

    @Test func evictsTheLeastRecentlyUsedImageOverTheByteLimit() async throws {
        let renderer = patientRenderer()
        func bytes(_ diagram: MermaidDiagram) -> Int {
            diagram.image.cgImage.map { $0.width * $0.height * 4 } ?? 0
        }
        let first = try diagram(await renderer.render(Self.flowchart, scale: 2, isDark: true))
        let second = try diagram(await renderer.render(Self.sequence, scale: 2, isDark: true))
        renderer.release()
        renderer.cacheCostLimit = bytes(first) + bytes(second) - 1

        _ = await renderer.render(Self.flowchart, scale: 2, isDark: true)
        _ = await renderer.render("flowchart LR\n  A -->", scale: 2, isDark: true)
        _ = await renderer.render(Self.sequence, scale: 2, isDark: true)

        #expect(renderer.cached(Self.flowchart, scale: 2, isDark: true) == nil)
        #expect(renderer.cached(Self.sequence, scale: 2, isDark: true) != nil)
        // An error holds no image, so it costs nothing and stays.
        #expect(renderer.cached("flowchart LR\n  A -->", scale: 2, isDark: true) != nil)
    }

    @Test func timeoutStopsAndTheNextRenderWorks() async throws {
        let renderer = patientRenderer()
        renderer.timeout = .milliseconds(1)
        #expect(await renderer.render(Self.flowchart, scale: 2, isDark: true) == .stopped)
        #expect(!renderer.isHoldingWebView)
        #expect(renderer.cached(Self.flowchart, scale: 2, isDark: true) == nil)
        renderer.timeout = .seconds(60)
        _ = try diagram(await renderer.render(Self.flowchart, scale: 2, isDark: true))
    }

    @Test func aDeadWebContentProcessIsReplaced() async throws {
        let renderer = patientRenderer()
        _ = try diagram(await renderer.render(Self.flowchart, scale: 2, isDark: true))
        // Hold the next render inside the page until the test lets it go.
        _ = try await renderer.evaluateForTesting("""
            const render = globalThis.coderRenderMermaid;
            globalThis.coderRenderStarted = new Promise(resolve => {
                globalThis.coderRenderMermaid = async source => {
                    resolve();
                    await new Promise(release => { globalThis.coderReleaseRender = release; });
                    return render(source);
                };
            });
            """)
        async let second = renderer.render(Self.sequence, scale: 2, isDark: true)
        _ = try await renderer.evaluateForTesting("await coderRenderStarted")
        // Kill the page while the render is in it; its answer comes too late.
        let killed = try #require(renderer.simulateWebContentTermination())
        _ = try await killed.callAsyncJavaScript("coderReleaseRender()", contentWorld: .page)
        _ = try diagram(await second)
        #expect(renderer.isHoldingWebView)
    }

    @Test func releasesTheWebViewWhenIdleAndOnRelease() async throws {
        let renderer = patientRenderer()
        renderer.idleRelease = .milliseconds(200)
        _ = try diagram(await renderer.render(Self.flowchart, scale: 2, isDark: true))
        #expect(renderer.isHoldingWebView)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!renderer.isHoldingWebView)
        _ = try diagram(await renderer.render(Self.sequence, scale: 2, isDark: true))
        renderer.release()
        #expect(!renderer.isHoldingWebView)
        #expect(renderer.cached(Self.sequence, scale: 2, isDark: true) == nil)
    }
}

/// A renderer with room for a loaded host. The first render of a run also
/// starts the web content process and loads the bundle and the fonts, which
/// took more than the app's 10 s on a host running 17 simulators. The limit
/// itself is `timeoutStopsAndTheNextRenderWorks`'s subject.
@MainActor
func patientRenderer() -> MermaidRenderer {
    let renderer = MermaidRenderer()
    renderer.timeout = .seconds(60)
    return renderer
}

/// Waits up to `timeout` for `condition`. Starting a web content process
/// and its network process took more than 5 s on a loaded host.
@MainActor
func waitUntil(timeout: Duration = .seconds(30), _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(100))
    }
}

/// Pixels with any opacity: the page background is transparent, so a blank
/// snapshot has none.
@MainActor
func paintedPixels(_ image: UIImage) -> Int {
    guard let cgImage = image.cgImage else { return 0 }
    let width = cgImage.width, height = cgImage.height
    var data = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(
            data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
    }
    guard drawn else { return 0 }
    return stride(from: 3, to: data.count, by: 4).reduce(0) { $0 + (data[$1] > 0 ? 1 : 0) }
}
#endif
