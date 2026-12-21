import CoderModels
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import ConversationFeature

private func json(_ text: String) -> JSONValue {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

private func computer(_ base64: String, text: String? = nil) -> MergedTool {
    let textField = text.map { #","text":"\#($0)""# } ?? ""
    return MergedTool(
        id: "shot", name: "computer", args: json(#"{"action":"screenshot"}"#),
        result: json(#"{"data":"\#(base64)","mime_type":"image/png"\#(textField)}"#), isError: false, status: .completed
    )
}

/// Noise, so PNG cannot compress it and a large image stays large.
private func noise(_ size: CGSize) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    var seed: UInt64 = 42
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
        for y in stride(from: 0, to: Int(size.height), by: 8) {
            for x in stride(from: 0, to: Int(size.width), by: 8) {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                UIColor(white: CGFloat(seed >> 56) / 255, alpha: 1).setFill()
                context.fill(CGRect(x: x, y: y, width: 8, height: 8))
            }
        }
    }
}

/// `image` encoded as `type` with an EXIF orientation.
private func encoded(_ image: UIImage, _ type: UTType, orientation: Int = 1) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(image.cgImage), [kCGImagePropertyOrientation: orientation] as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private func presentedImage(_ tool: MergedTool) -> ToolImage? {
    guard case .image(let image)? = presentTool(tool)?.body else { return nil }
    return image
}

@Suite("Tool result images")
struct ToolImageTests {
    @Test("The header gives the oriented pixel size of a PNG, a JPEG and a HEIC")
    func headerSizes() throws {
        let image = noise(CGSize(width: 64, height: 40))
        for type in [UTType.png, .jpeg, .heic] {
            #expect(toolImagePixelSize(try encoded(image, type)) == CGSize(width: 64, height: 40), "\(type)")
        }
        // Orientation 6 turns the image a quarter.
        #expect(toolImagePixelSize(try encoded(image, .jpeg, orientation: 6)) == CGSize(width: 40, height: 64))
    }

    @Test("A large screenshot is sized from its first 64 KB, and its base64 is kept as the result sent it")
    func largeScreenshot() throws {
        let base64 = try encoded(noise(CGSize(width: 1600, height: 1000)), .png).base64EncodedString()
        #expect(base64.utf8.count > 65_536)
        let image = try #require(presentedImage(computer(base64)))
        #expect(image.pixelSize == CGSize(width: 1600, height: 1000))
        #expect(image.base64 == base64)
        #expect(image.cacheKey == "shot#\(base64.utf8.count)")
    }

    @Test("A tap opens the result's own bytes, name and media type")
    func tapOpensOriginal() throws {
        let original = try encoded(noise(CGSize(width: 1600, height: 1000)), .png)
        let image = try #require(presentedImage(computer(original.base64EncodedString())))
        #expect(image.file.data.flatMap { Data(base64Encoded: $0) } == original)
        #expect(image.file.mediaType == "image/png")
        #expect(image.file.name == "Screenshot.png")
        #expect(image.label == "Screenshot from computer tool")
    }

    @Test("Text that is not base64 leaves the card its text, short or long")
    func invalidBase64() {
        let short = presentTool(computer("not base64!", text: "fallback"))
        #expect(short?.body == .text("fallback", isError: false))
        let long = String(repeating: "A", count: 70_000) + "!!!!"
        #expect(presentTool(computer(long, text: "fallback"))?.body == .text("fallback", isError: false))
        let badLength = String(repeating: "A", count: 70_001)
        #expect(presentTool(computer(badLength, text: "fallback"))?.body == .text("fallback", isError: false))
    }

    @Test("Base64 bytes that are not an image keep an image body with no size, which shows nothing")
    func notAnImage() throws {
        let image = try #require(presentedImage(computer(Data("hello".utf8).base64EncodedString())))
        #expect(image.pixelSize == nil)
    }

    @Test("A long result whose tail is not base64 passes the header check, and its thumbnail fails to decode")
    func corruptTail() async throws {
        let valid = try encoded(noise(CGSize(width: 1600, height: 1000)), .png).base64EncodedString()
        var corrupt = Array(valid.utf8)
        corrupt[corrupt.count - 10] = UInt8(ascii: "!")
        let base64 = try #require(String(bytes: corrupt, encoding: .utf8))
        let image = try #require(presentedImage(computer(base64)))
        #expect(image.pixelSize == CGSize(width: 1600, height: 1000))
        #expect(await ToolImageThumbnails.decode(base64: base64, maxPixelSize: 400) == nil)
    }

    @Test("A thumbnail is drawn at the size asked, and a smaller image keeps its own")
    func thumbnailSize() async throws {
        let base64 = try encoded(noise(CGSize(width: 1600, height: 1000)), .png).base64EncodedString()
        let thumbnail = try #require(await ToolImageThumbnails.decode(base64: base64, maxPixelSize: 400))
        #expect(thumbnail.cgImage?.width == 400)
        #expect(thumbnail.cgImage?.height == 250)
        let small = try #require(await ToolImageThumbnails.decode(base64: base64, maxPixelSize: 4000))
        #expect(small.cgImage?.width == 1600)
    }

    @Test("A GIF and a HEIC draw their first frame as before")
    func otherFormats() async throws {
        let image = noise(CGSize(width: 64, height: 40))
        for type in [UTType.gif, .heic] {
            let base64 = try encoded(image, type).base64EncodedString()
            let thumbnail = await ToolImageThumbnails.decode(base64: base64, maxPixelSize: 64)
            #expect(thumbnail?.cgImage?.width == 64, "\(type)")
        }
    }

    @Test("The frame keeps the aspect, stops at 384 points tall and at the column, and does not upscale")
    func frame() {
        let tall = ToolImageFrame(pixelSize: CGSize(width: 1179, height: 2556))
        let tallSize = tall.frameSize(column: 340)
        #expect(tallSize.height == 384)
        #expect(abs(tallSize.width - 384 * 1179 / 2556) < 0.001)
        #expect(ToolImageFrame(pixelSize: CGSize(width: 240, height: 150)).frameSize(column: 340) == CGSize(width: 240, height: 150))
        #expect(ToolImageFrame(pixelSize: CGSize(width: 1280, height: 800)).frameSize(column: 340) == CGSize(width: 340, height: 212.5))
        let wide = ToolImageFrame(pixelSize: CGSize(width: 1280, height: 800)).frameSize(column: 900)
        #expect(abs(wide.width - 614.4) < 0.001)
        #expect(abs(wide.height - 384) < 0.001)
    }
}

@Suite("Tool image thumbnail cache")
struct ToolImageThumbnailCacheTests {
    private func image(_ side: Int) -> UIImage {
        noise(CGSize(width: side, height: side))
    }

    @Test("The decoded bytes stay under the limit, dropping the least recently used")
    func costBound() throws {
        let one = ToolImageThumbnails.cost(of: image(64))
        let cache = ToolImageThumbnails(costLimit: one * 3, center: NotificationCenter())
        for key in ["a", "b", "c"] { cache.insert(image(64), for: key, maxPixelSize: 64) }
        #expect(cache.entry(for: "a")?.maxPixelSize == 64)
        cache.insert(image(64), for: "d", maxPixelSize: 64)
        #expect(cache.totalCost <= cache.costLimit)
        #expect(cache.entry(for: "b") == nil)
        #expect(cache.entry(for: "a")?.maxPixelSize == 64)
        #expect(cache.entry(for: "d")?.maxPixelSize == 64)
        cache.insert(image(256), for: "huge", maxPixelSize: 256)
        #expect(cache.entry(for: "huge") == nil)
        #expect(cache.totalCost <= cache.costLimit)
    }

    @Test("A new width replaces the image's thumbnail rather than keeping both")
    func newWidthReplaces() {
        let cache = ToolImageThumbnails(costLimit: 64 * 1024 * 1024, center: NotificationCenter())
        cache.insert(image(64), for: "a", maxPixelSize: 64)
        cache.insert(image(32), for: "a", maxPixelSize: 32)
        #expect(cache.entry(for: "a")?.maxPixelSize == 32)
        #expect(cache.totalCost == ToolImageThumbnails.cost(of: image(32)))
    }

    @Test("A memory warning empties the cache")
    func memoryWarning() {
        let center = NotificationCenter()
        let cache = ToolImageThumbnails(costLimit: 64 * 1024 * 1024, center: center)
        cache.insert(image(64), for: "a", maxPixelSize: 64)
        center.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #expect(cache.entry(for: "a") == nil)
        #expect(cache.totalCost == 0)
    }
}
