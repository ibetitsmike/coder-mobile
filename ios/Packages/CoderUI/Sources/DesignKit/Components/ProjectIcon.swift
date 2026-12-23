import CoderModels
import ImageIO
import SwiftUI
import UIKit

/// Loads and keeps the images `icon` fields point to, decoded once at
/// tile size. A failed icon is not asked for again for a minute, so a
/// list of rows does not refetch it on every appearance. A render that
/// ran out of time is queued again at once, a few times, before it counts
/// as failed.
///
/// A deployment's `/emojis/<code points>.png` is drawn from the emoji font
/// instead of fetched: it is the same Apple art. An SVG, and an image with
/// one of the web's dark-theme modes, is drawn by `rasterizer`.
@MainActor
@Observable
public final class RemoteIconStore {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    /// Enough pixels for the largest tile, 52 pt, at 3x.
    nonisolated static let maxPixelSize = 160
    static let retryAfter: TimeInterval = 60
    static let renderRetries = 3

    public let deployment: URL
    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private let rasterizer: any IconRasterizing
    @ObservationIgnored private let now: () -> Date
    private var images: [URL: UIImage] = [:]
    @ObservationIgnored private var loading: Set<URL> = []
    @ObservationIgnored private(set) var failedAt: [URL: Date] = [:]

    public init(
        deployment: URL,
        now: @escaping () -> Date = Date.init,
        rasterizer: any IconRasterizing = SVGRasterizer.shared,
        fetch: @escaping Fetch
    ) {
        self.deployment = deployment
        self.now = now
        self.rasterizer = rasterizer
        self.fetch = fetch
    }

    public func image(for icon: String) -> UIImage? {
        IconURL.resolve(icon, deployment: deployment).flatMap { images[$0] }
    }

    public func load(_ icon: String) {
        guard let url = IconURL.resolve(icon, deployment: deployment), images[url] == nil, !loading.contains(url) else { return }
        if let emoji = IconURL.emoji(icon, deployment: deployment) {
            images[url] = Self.draw(emoji)
            return
        }
        if let failed = failedAt[url], now().timeIntervalSince(failed) < Self.retryAfter { return }
        loading.insert(url)
        let fetch = fetch
        let filter = IconURL.darkThemeFilter(icon, deployment: deployment)
        Task {
            let prepared = await Task.detached(priority: .utility) {
                (try? await fetch(url)).flatMap { Self.prepare($0, url: url, filter: filter) }
            }.value
            var result: IconRaster
            switch prepared {
            case .decoded(let image):
                result = .image(image)
            case .rasterize(let data, let mimeType):
                result = await rasterizer.rasterize(data, mimeType: mimeType, filter: filter)
                for _ in 0..<Self.renderRetries where result == .retry {
                    result = await rasterizer.rasterize(data, mimeType: mimeType, filter: filter)
                }
            case nil:
                result = .invalid
            }
            loading.remove(url)
            if case .image(let image) = result {
                failedAt[url] = nil
                images[url] = image
            } else {
                failedAt[url] = now()
            }
        }
    }

    enum Prepared: Sendable {
        case decoded(UIImage)
        case rasterize(Data, mimeType: String)
    }

    /// An SVG by its path or its first bytes, else an ImageIO image, which
    /// goes through the rasterizer only for its dark-theme filter.
    nonisolated static func prepare(_ data: Data, url: URL, filter: String?) -> Prepared? {
        if url.pathExtension.lowercased() == "svg" || isSVG(data) {
            return data.count <= SVGRasterizer.maxBytes ? .rasterize(data, mimeType: "image/svg+xml") : nil
        }
        guard let image = decode(data) else { return nil }
        guard filter != nil else { return .decoded(image) }
        return image.pngData().map { .rasterize($0, mimeType: "image/png") }
    }

    nonisolated static func isSVG(_ data: Data) -> Bool {
        let head = String(decoding: data.prefix(256), as: UTF8.self)
            .trimmingPrefix("\u{FEFF}")
            .drop { $0.isWhitespace }
        return head.hasPrefix("<svg") || head.hasPrefix("<?xml")
    }

    /// PNG, JPEG, GIF (its first frame) and WebP, scaled down to
    /// `maxPixelSize`; nil for anything ImageIO cannot read.
    nonisolated static func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// `emoji` at `maxPixelSize`, filling the square as the web's Apple PNG
    /// does.
    static func draw(_ emoji: String) -> UIImage {
        let side = CGFloat(maxPixelSize)
        let text = NSAttributedString(string: emoji, attributes: [.font: UIFont.systemFont(ofSize: side * 0.8)])
        let size = text.size()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            text.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2))
        }
    }
}

extension EnvironmentValues {
    /// Nil where no deployment is signed in: every project shows its letter.
    @Entry public var remoteIcons: RemoteIconStore?
}

/// The tile of a project, organization or MCP server: its icon image when
/// one has loaded, else the letter
/// tile (DECISIONS.md Q9).
public struct ProjectIcon: View {
    let name: String
    let icon: String
    let size: CGFloat
    @Environment(\.remoteIcons) private var store

    public init(name: String, icon: String, size: CGFloat = CoderMetrics.tileSize) {
        self.name = name
        self.icon = icon
        self.size = size
    }

    public var body: some View {
        ProjectTile(name: name, image: store?.image(for: icon), size: size)
            .task(id: icon) { store?.load(icon) }
    }
}

/// The tile for an image already in hand, as system menu rows need.
public struct ProjectTile: View {
    let name: String
    let image: UIImage?
    let size: CGFloat

    public init(name: String, image: UIImage?, size: CGFloat = CoderMetrics.tileSize) {
        self.name = name
        self.image = image
        self.size = size
    }

    public var body: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size * 0.7, height: size * 0.7)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: LetterTile.radius(size), style: .continuous)
                        .fill(CoderColor.surfaceTertiary)
                )
                .accessibilityHidden(true)
        } else {
            LetterTile(name, size: size)
        }
    }
}
