@testable import DesignKit
import Foundation
import Testing
import UIKit

@MainActor
@Suite("Project icon loading")
struct RemoteIconStoreTests {
    final class Fetches: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [String] = []
        func record(_ url: URL) { lock.withLock { urls.append(url.absoluteString) } }
        var all: [String] { lock.withLock { urls } }
    }

    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value += seconds } }
    }

    /// Draws every icon as a blue square, or gives the queued results
    /// first, or fails when told to.
    final class FakeRasterizer: IconRasterizing {
        var calls: [(mimeType: String, filter: String?)] = []
        var fails = false
        var results: [IconRaster] = []
        func rasterize(_ data: Data, mimeType: String, filter: String?) async -> IconRaster {
            calls.append((mimeType, filter))
            try? await Task.sleep(for: .milliseconds(20))
            if !results.isEmpty { return results.removeFirst() }
            return fails ? .invalid : .image(UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
                UIColor.blue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
            })
        }
    }

    let fetches = Fetches()
    let clock = Clock()
    let rasterizer = FakeRasterizer()
    static let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 4 4"><rect width="4" height="4" fill="red"/></svg>"#.utf8)

    static let png: Data = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 200)).image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
    }.pngData()!

    private func store(serving data: Data) -> RemoteIconStore {
        let fetches = fetches
        let clock = clock
        return RemoteIconStore(deployment: URL(string: "https://coder.example.com")!, now: { clock.now }, rasterizer: rasterizer) { url in
            fetches.record(url)
            return data
        }
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("A path loads from the deployment once and is kept at tile size")
    func loadsResolvedPathOnce() async throws {
        let store = store(serving: Self.png)
        store.load("/icon/demo.png")
        store.load("/icon/demo.png")
        try await waitFor { store.image(for: "/icon/demo.png") != nil }
        let image = try #require(store.image(for: "/icon/demo.png"))
        #expect(max(image.size.width * image.scale, image.size.height * image.scale) <= CGFloat(RemoteIconStore.maxPixelSize))
        store.load("/icon/demo.png")
        try await Task.sleep(for: .milliseconds(30))
        #expect(fetches.all == ["https://coder.example.com/icon/demo.png"])
        #expect(rasterizer.calls.isEmpty)
    }

    @Test("An undecodable icon falls back and is asked for again only after a minute")
    func failureFallsBackAndRetriesLater() async throws {
        let store = store(serving: Data("<html>not an image</html>".utf8))
        store.load("/icon/broken.png")
        try await waitFor { !store.failedAt.isEmpty }
        #expect(store.image(for: "/icon/broken.png") == nil)
        store.load("/icon/broken.png")
        try await Task.sleep(for: .milliseconds(30))
        #expect(fetches.all.count == 1)
        clock.advance(RemoteIconStore.retryAfter)
        store.load("/icon/broken.png")
        try await waitFor { fetches.all.count == 2 }
        #expect(fetches.all.count == 2)
    }

    @Test("An empty icon fetches nothing")
    func emptyIconFetchesNothing() async throws {
        let store = store(serving: Self.png)
        store.load("")
        store.load("  ")
        try await Task.sleep(for: .milliseconds(30))
        #expect(fetches.all.isEmpty)
        #expect(store.image(for: "") == nil)
    }

    @Test("An SVG, by its path or its body, is drawn by the rasterizer with its dark-theme filter")
    func svgGoesToRasterizer() async throws {
        let store = store(serving: Self.svg)
        store.load("/icon/github.svg")
        store.load("https://icons.example.org/logo")
        try await waitFor { store.image(for: "/icon/github.svg") != nil && store.image(for: "https://icons.example.org/logo") != nil }
        #expect(rasterizer.calls.map(\.mimeType) == ["image/svg+xml", "image/svg+xml"])
        #expect(Set(rasterizer.calls.map(\.filter)) == [nil, "grayscale(100%) contrast(0%) brightness(250%)"])
    }

    @Test("A theme change draws the icons again and keeps the old one until then")
    func themeChange() async throws {
        let store = store(serving: Self.svg)
        store.load("/icon/github.svg")
        try await waitFor { store.image(for: "/icon/github.svg") != nil }
        store.isDark = false
        #expect(store.image(for: "/icon/github.svg") != nil)
        try await waitFor { rasterizer.calls.count == 2 }
        #expect(rasterizer.calls.last?.filter == "grayscale(100%) contrast(0%) brightness(40%)")
    }

    @Test("A PNG with a dark-theme mode is drawn by the rasterizer; one without is not")
    func pngWithModeGoesToRasterizer() async throws {
        let store = store(serving: Self.png)
        store.load("/icon/aws.png?blackWithColor")
        try await waitFor { store.image(for: "/icon/aws.png?blackWithColor") != nil }
        #expect(rasterizer.calls.map(\.mimeType) == ["image/png"])
        #expect(rasterizer.calls.first?.filter == "invert(1) hue-rotate(180deg)")
    }

    @Test("A deployment emoji path is drawn from the emoji font without a fetch")
    func emojiValueDrawsLocally() async throws {
        let store = store(serving: Self.png)
        store.load("/emojis/1f44b-1f3fd.png")
        let image = try #require(store.image(for: "/emojis/1f44b-1f3fd.png"))
        #expect(image.size.width * image.scale == CGFloat(RemoteIconStore.maxPixelSize))
        // Not an emoji: fetched as any other image.
        store.load("/emojis/zz.png")
        try await waitFor { fetches.all.count == 1 }
        #expect(fetches.all == ["https://coder.example.com/emojis/zz.png"])
        #expect(rasterizer.calls.isEmpty)
    }

    @Test("A failed SVG keeps the letter tile and is drawn again only after a minute")
    func failedSVGKeepsLetterAndRetriesAfterAMinute() async throws {
        let store = store(serving: Self.svg)
        rasterizer.fails = true
        store.load("/icon/docker.svg")
        try await waitFor { !store.failedAt.isEmpty }
        #expect(rasterizer.calls.count == 1)
        #expect(store.image(for: "/icon/docker.svg") == nil)
        store.load("/icon/docker.svg")
        try await Task.sleep(for: .milliseconds(30))
        #expect(fetches.all.count == 1)
        rasterizer.fails = false
        clock.advance(RemoteIconStore.retryAfter)
        store.load("/icon/docker.svg")
        try await waitFor { store.image(for: "/icon/docker.svg") != nil }
        #expect(fetches.all.count == 2)
    }

    @Test("An SVG whose render ran out of time is drawn again at once")
    func timedOutIconRetriesSoon() async throws {
        let store = store(serving: Self.svg)
        rasterizer.results = [.retry, .retry]
        store.load("/icon/docker.svg")
        try await waitFor { store.image(for: "/icon/docker.svg") != nil }
        #expect(store.image(for: "/icon/docker.svg") != nil)
        #expect(rasterizer.calls.count == 3)
        #expect(fetches.all.count == 1)
        #expect(store.failedAt.isEmpty)
    }

    @Test("An SVG that keeps running out of time waits a minute like a failed one")
    func iconThatKeepsTimingOutWaitsAMinute() async throws {
        let store = store(serving: Self.svg)
        rasterizer.results = Array(repeating: .retry, count: RemoteIconStore.renderRetries + 1)
        store.load("/icon/docker.svg")
        try await waitFor { !store.failedAt.isEmpty }
        #expect(rasterizer.calls.count == RemoteIconStore.renderRetries + 1)
        store.load("/icon/docker.svg")
        try await Task.sleep(for: .milliseconds(30))
        #expect(fetches.all.count == 1)
        #expect(store.image(for: "/icon/docker.svg") == nil)
    }

    @Test("An SVG over the size cap is not drawn")
    func oversizedSVGRejected() async throws {
        let store = store(serving: Data(repeating: 0x20, count: SVGRasterizer.maxBytes) + Self.svg)
        store.load("/icon/huge.svg")
        try await waitFor { !store.failedAt.isEmpty }
        #expect(store.image(for: "/icon/huge.svg") == nil)
        #expect(rasterizer.calls.isEmpty)
    }

    @Test("Tiles asking for one SVG at once share one fetch and one render")
    func concurrentRequestsShareOneRender() async throws {
        let store = store(serving: Self.svg)
        for _ in 0..<5 { store.load("/icon/docker.svg") }
        try await waitFor { store.image(for: "/icon/docker.svg") != nil }
        for _ in 0..<5 { store.load("/icon/docker.svg") }
        try await Task.sleep(for: .milliseconds(30))
        #expect(fetches.all.count == 1)
        #expect(rasterizer.calls.count == 1)
    }
}
