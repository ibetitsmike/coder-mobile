@testable import DesignKit
import Foundation
import Network
import Testing
import UIKit
import WebKit

@MainActor
@Suite(.serialized)
struct SVGRasterizerTests {
    static func svg(_ body: String, viewBox: String = "0 0 10 10") -> Data {
        Data(#"<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="\#(viewBox)">\#(body)</svg>"#.utf8)
    }

    static let redSquare = svg(##"<rect width="10" height="10" fill="#ff0000"/>"##)
    static let blackSquare = svg(##"<rect width="10" height="10" fill="#000000"/>"##)

    @Test func rendersValidSVG() async throws {
        let rasterizer = patientRasterizer()
        let image = try #require(await rasterizer.rasterize(Self.redSquare, mimeType: "image/svg+xml", filter: nil).drawn)
        #expect(image.size.width * image.scale == CGFloat(RemoteIconStore.maxPixelSize))
        let center = try #require(pixel(image, x: 80, y: 80))
        #expect(center.red > 200 && center.green < 40 && center.blue < 40 && center.alpha > 200)
    }

    @Test func invalidSVGFails() async throws {
        let rasterizer = patientRasterizer()
        #expect(await rasterizer.rasterize(Data("<svg><rect".utf8), mimeType: "image/svg+xml", filter: nil) == .invalid)
        #expect(await rasterizer.rasterize(Data("<html>Not found</html>".utf8), mimeType: "image/svg+xml", filter: nil) == .invalid)
        // A bad icon leaves the page usable for the next one.
        #expect(await rasterizer.rasterize(Self.redSquare, mimeType: "image/svg+xml", filter: nil).drawn != nil)
    }

    @Test func monochromeFilterApplied() async throws {
        let rasterizer = patientRasterizer()
        let plain = try #require(await rasterizer.rasterize(Self.blackSquare, mimeType: "image/svg+xml", filter: nil).drawn)
        let filtered = try #require(await rasterizer.rasterize(
            Self.blackSquare, mimeType: "image/svg+xml", filter: "grayscale(100%) contrast(0%) brightness(250%)"
        ).drawn)
        #expect(try #require(pixel(plain, x: 80, y: 80)).red < 30)
        #expect(try #require(pixel(filtered, x: 80, y: 80)).red > 200)
    }

    @Test func pngIsDrawnWithItsFilter() async throws {
        let rasterizer = patientRasterizer()
        let png = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }.pngData()!
        let image = try #require(await rasterizer.rasterize(png, mimeType: "image/png", filter: "invert(1) hue-rotate(180deg)").drawn)
        #expect(try #require(pixel(image, x: 80, y: 80)).red > 200)
    }

    @Test func scriptInSVGDoesNotRun() async throws {
        let server = try await IconCountingServer()
        let base = "http://127.0.0.1:\(server.port)"
        let rasterizer = patientRasterizer()
        let svg = Self.svg(##"""
            <script>fetch("\##(base)/script"); new Image().src = "\##(base)/image";</script>
            <rect width="10" height="10" fill="#ff0000" onload="fetch('\##(base)/onload')"/>
            """##)
        #expect(await rasterizer.rasterize(svg, mimeType: "image/svg+xml", filter: nil).drawn != nil)
        try await Task.sleep(for: .seconds(1))
        #expect(server.count == 0)
    }

    @Test func externalHrefNotFetched() async throws {
        let server = try await IconCountingServer()
        let base = "http://127.0.0.1:\(server.port)"
        let svg = Self.svg(##"""
            <style>@import url("\##(base)/import.css"); rect { fill: url("\##(base)/paint.svg#p"); }</style>
            <image href="\##(base)/href.png" width="10" height="10"/>
            <image xlink:href="\##(base)/xlink.png" width="10" height="10"/>
            <use href="\##(base)/use.svg#shape"/>
            <rect width="10" height="10"/>
            """##)
        // A render that timed out would prove nothing about its loads.
        #expect(await patientRasterizer().rasterize(svg, mimeType: "image/svg+xml", filter: nil).drawn != nil)
        try await Task.sleep(for: .seconds(1))
        #expect(server.count == 0)

        // The control: the same SVG inline in an ordinary page does reach
        // the server, so the zero above means the rasterizer stopped it.
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        webView.loadHTMLString(String(decoding: svg, as: UTF8.self), baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(30)
        while server.count == 0, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(server.count > 0)
    }

    @Test func iconQueuedBehindATimedOutOneStillRenders() async throws {
        let rasterizer = SVGRasterizer()
        rasterizer.timeout = .seconds(1)
        // The page never answers the next icon.
        _ = try await rasterizer.evaluateForTesting("globalThis.coderRasterize = () => new Promise(() => {})")
        let hung = Task { await rasterizer.rasterize(Self.redSquare, mimeType: "image/svg+xml", filter: nil) }
        try await Task.sleep(for: .milliseconds(300))
        let queued = Task { await rasterizer.rasterize(Self.blackSquare, mimeType: "image/svg+xml", filter: nil) }
        // Room for a busy simulator's first render on the new page.
        rasterizer.timeout = .seconds(15)
        #expect(await hung.value == .retry)
        let image = try #require(await queued.value.drawn)
        #expect(try #require(pixel(image, x: 80, y: 80)).red < 30)
    }

    @Test func releasesTheWebViewWhenIdle() async throws {
        let rasterizer = patientRasterizer()
        rasterizer.idleRelease = .milliseconds(200)
        _ = await rasterizer.rasterize(Self.redSquare, mimeType: "image/svg+xml", filter: nil)
        #expect(rasterizer.isHoldingWebView)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!rasterizer.isHoldingWebView)
        #expect(await rasterizer.rasterize(Self.redSquare, mimeType: "image/svg+xml", filter: nil).drawn != nil)
    }

    @Test func oversizedInputIsRefused() async throws {
        let data = Data(repeating: 0x20, count: SVGRasterizer.maxBytes) + Self.redSquare
        #expect(await patientRasterizer().rasterize(data, mimeType: "image/svg+xml", filter: nil) == .invalid)
    }

    @Test func warmUpDoesNotCountAgainstTheIconLimit() async throws {
        let rasterizer = patientRasterizer()
        rasterizer.timeout = .seconds(2)
        rasterizer.pageLoadDelay = .seconds(4)
        #expect(await rasterizer.rasterize(Self.redSquare, mimeType: "image/svg+xml", filter: nil).drawn != nil)
    }

    @Test func warmUpThatRunsOutOfTimeAsksForARetry() async throws {
        let rasterizer = patientRasterizer()
        rasterizer.warmUpTimeout = .milliseconds(500)
        rasterizer.pageLoadDelay = .seconds(30)
        #expect(await rasterizer.rasterize(Self.redSquare, mimeType: "image/svg+xml", filter: nil) == .retry)
        #expect(!rasterizer.isHoldingWebView)
        rasterizer.warmUpTimeout = .seconds(60)
        rasterizer.pageLoadDelay = nil
        #expect(await rasterizer.rasterize(Self.redSquare, mimeType: "image/svg+xml", filter: nil).drawn != nil)
    }

    /// Room for a loaded host. The limits themselves are the subject of
    /// the timeout and warm-up tests.
    private func patientRasterizer() -> SVGRasterizer {
        let rasterizer = SVGRasterizer()
        rasterizer.timeout = .seconds(60)
        rasterizer.warmUpTimeout = .seconds(60)
        return rasterizer
    }

    private struct Pixel {
        var red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8
    }

    private func pixel(_ image: UIImage, x: Int, y: Int) -> Pixel? {
        guard let cgImage = image.cgImage else { return nil }
        var data = [UInt8](repeating: 0, count: 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(x: -x, y: y - cgImage.height + 1, width: cgImage.width, height: cgImage.height))
            return true
        }
        return drawn ? Pixel(red: data[0], green: data[1], blue: data[2], alpha: data[3]) : nil
    }
}

extension IconRaster {
    var drawn: UIImage? {
        if case .image(let image) = self { image } else { nil }
    }
}

/// A loopback HTTP server that counts the connections it gets.
final class IconCountingServer: @unchecked Sendable {
    private final class Counter: @unchecked Sendable {
        let lock = NSLock()
        var value = 0
    }

    private let listener: NWListener
    private let counter = Counter()
    let port: UInt16

    init() async throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let counter = counter
        listener.newConnectionHandler = { connection in
            counter.lock.withLock { counter.value += 1 }
            connection.start(queue: .global())
            let response = "HTTP/1.1 200 OK\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
        let ready = AsyncStream<UInt16> { continuation in
            listener.stateUpdateHandler = { state in
                if case .ready = state, let port = listener.port?.rawValue { continuation.yield(port); continuation.finish() }
            }
        }
        listener.start(queue: .global())
        var iterator = ready.makeAsyncIterator()
        port = await iterator.next() ?? 0
        self.listener = listener
    }

    var count: Int { counter.lock.withLock { counter.value } }

    deinit { listener.cancel() }
}
