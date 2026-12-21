import CoderModels
import Foundation
import ImageIO
import Synchronization
import UIKit

/// The base64 characters read for the header: 48 KB of bytes, which holds
/// a PNG `IHDR`, a JPEG `SOF` after typical EXIF, and a HEIC `ispe`.
private let headerPrefixLength = 65_536

/// A tool result image, or nil when `base64` is not base64, which leaves
/// the card its text body as before.
///
/// A long result is checked by its length and its first 64 KB only, so the
/// card does not decode megabytes on the main thread whenever it updates.
/// A result whose later characters are not base64 passes; its thumbnail
/// then fails to decode and the card shows no image (`ToolImageView`).
func toolImage(base64: String, mediaType: String, label: String, fileName: String, key: String) -> ToolImage? {
#if DEBUG
    let span = StreamPerfSpans.begin()
    defer { StreamPerfSpans.end("toolImage.header", span) }
#endif
    let length = base64.utf8.count
    let header: Data
    if length <= headerPrefixLength {
        guard let data = toolImageBytes(base64) else { return nil }
        header = data
    } else {
        // Padding may only end the text, and the text comes in groups of four.
        let prefix = base64.utf8.prefix(headerPrefixLength)
        guard length.isMultiple(of: 4), !prefix.contains(UInt8(ascii: "=")),
              let data = Data(base64Encoded: Data(prefix))
        else { return nil }
        header = data
    }
    var pixelSize = toolImagePixelSize(header)
    if pixelSize == nil, length > headerPrefixLength {
        // The header is past the prefix: read it from the whole image.
        guard let data = toolImageBytes(base64) else { return nil }
        pixelSize = toolImagePixelSize(data)
    }
    return ToolImage(
        base64: base64, mediaType: mediaType, pixelSize: pixelSize, cacheKey: "\(key)#\(length)",
        label: label, fileName: fileName
    )
}

private func toolImageBytes(_ base64: String) -> Data? {
#if DEBUG
    StreamPerfSpans.measure("toolImage.base64") { Data(base64Encoded: base64) }
#else
    Data(base64Encoded: base64)
#endif
}

/// The oriented pixel size ImageIO reads from the start of an image.
func toolImagePixelSize(_ data: Data) -> CGSize? {
    guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
          let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
          width > 0, height > 0
    else { return nil }
    // EXIF orientations 5 to 8 turn the image a quarter.
    let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    return (5...8).contains(orientation) ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
}

/// Downsampled tool images, one per image at the size it was last drawn,
/// bounded by decoded bytes and emptied on a memory warning.
final class ToolImageThumbnails: Sendable {
    static let shared = ToolImageThumbnails(costLimit: 48 * 1024 * 1024)

    private struct Entry {
        var image: UIImage
        var maxPixelSize: Int
        var cost: Int
        var lastUse: UInt64
    }

    private struct State {
        var entries: [String: Entry] = [:]
        var totalCost = 0
        var clock: UInt64 = 0
    }

    let costLimit: Int
    private let state = Mutex(State())

    init(costLimit: Int, center: NotificationCenter = .default) {
        self.costLimit = costLimit
        center.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: nil) { [weak self] _ in
            self?.removeAll()
        }
    }

    /// The thumbnail of `key` and the size it was drawn at.
    func entry(for key: String) -> (image: UIImage, maxPixelSize: Int)? {
        state.withLock { state in
            guard var entry = state.entries[key] else { return nil }
            state.clock += 1
            entry.lastUse = state.clock
            state.entries[key] = entry
            return (entry.image, entry.maxPixelSize)
        }
    }

    /// Keeps `image` as the thumbnail of `key`, replacing one of another
    /// size, then drops the least recently used until the cost fits.
    func insert(_ image: UIImage, for key: String, maxPixelSize: Int) {
        let cost = Self.cost(of: image)
        state.withLock { state in
            if let old = state.entries.removeValue(forKey: key) { state.totalCost -= old.cost }
            guard cost <= costLimit else { return }
            state.clock += 1
            state.entries[key] = Entry(image: image, maxPixelSize: maxPixelSize, cost: cost, lastUse: state.clock)
            state.totalCost += cost
            while state.totalCost > costLimit, let oldest = state.entries.min(by: { $0.value.lastUse < $1.value.lastUse }) {
                state.entries[oldest.key] = nil
                state.totalCost -= oldest.value.cost
            }
        }
    }

    func removeAll() {
        state.withLock { $0 = State() }
    }

    /// The decoded bytes the cache holds.
    var totalCost: Int { state.withLock { $0.totalCost } }

    static func cost(of image: UIImage) -> Int {
        guard let cgImage = image.cgImage else { return Int(image.size.width * image.size.height * image.scale * image.scale * 4) }
        return cgImage.bytesPerRow * cgImage.height
    }

    /// Decodes `base64` and draws it no larger than `maxPixelSize` on its
    /// long side; a smaller image keeps its own size. Runs off the main
    /// thread.
    static func decode(base64: String, maxPixelSize: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = Data(base64Encoded: base64),
                  let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: cgImage)
        }.value
    }
}
