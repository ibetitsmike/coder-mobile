import CoderModels
import Foundation
import ImageIO
import Observation
import SwiftUI

/// Where a Markdown image points, classified as `utils/externalImageSources.ts:14-49`
/// does against the deployment's origin.
public enum MarkdownImageSource: Hashable, Sendable {
    /// No source: nothing renders (`MarkdownImage.tsx:17-19`).
    case none
    /// A `data:` URL, decoded locally.
    case inline(String)
    /// The deployment's own origin, loaded without asking.
    case deployment(URL)
    /// Another origin, loaded only after the reader asks.
    case external(URL, host: String)
    /// A source that is never safe to load.
    case blocked

    public init(_ source: String, deployment: URL?) {
        guard !source.isEmpty else {
            self = .none
            return
        }
        // Browsers read backslashes in web URLs as slashes, so the web
        // treats any backslash as external, and its host and load follow
        // the browser's reading.
        if source.contains("\\") {
            self = Self.external(source.replacingOccurrences(of: "\\", with: "/"), deployment: deployment)
            return
        }
        guard let url = URL(string: source, relativeTo: deployment)?.absoluteURL, let scheme = url.scheme?.lowercased() else {
            self = .blocked
            return
        }
        switch scheme {
        case "data":
            self = .inline(source)
        case "http", "https":
            if let deployment, let origin = WebOrigin(deployment), WebOrigin(url) == origin {
                self = .deployment(url)
            } else {
                self = Self.external(source, deployment: deployment)
            }
        default:
            // `javascript:` and `blob:` have no host, so they end up blocked.
            self = Self.external(source, deployment: deployment)
        }
    }

    private static func external(_ source: String, deployment: URL?) -> MarkdownImageSource {
        guard let url = URL(string: source, relativeTo: deployment)?.absoluteURL,
              let host = url.host(percentEncoded: false), !host.isEmpty
        else { return .blocked }
        return .external(url, host: host)
    }
}

/// A network fetch the store asks the host app for.
public enum MarkdownImageFetch: Sendable {
    case deployment(URL)
    case external(URL)
}

/// A decoded image at its natural size, in points (one per image pixel,
/// as a browser lays out an `<img>`).
public final class MarkdownLoadedImage: Sendable {
    public let image: CGImage
    public let size: CGSize

    init(image: CGImage, size: CGSize) {
        self.image = image
        self.size = size
    }

    /// Decodes what ImageIO can read, so SVG, HTML and other text fail.
    /// Large images decode at most `maxPixelSize` on their long side.
    static func decode(_ data: Data, maxPixelSize: Int = 2048) -> MarkdownLoadedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetType(source) != nil,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maxPixelSize, max(width, height)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let oriented = image.width > image.height && height > width || image.height > image.width && width > height
        let size = oriented ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        return MarkdownLoadedImage(image: image, size: size)
    }
}

/// The images of one conversation visit: which external images the reader
/// agreed to load, per message, and the loads themselves. It lives on the
/// page's model so recycled rows neither ask again nor reload.
@MainActor
@Observable
public final class MarkdownImageStore {
    public enum Phase: Equatable {
        case loading
        case loaded(MarkdownLoadedImage)
        case failed

        public static func == (lhs: Phase, rhs: Phase) -> Bool {
            switch (lhs, rhs) {
            case (.loading, .loading), (.failed, .failed): true
            case (.loaded(let a), .loaded(let b)): a === b
            default: false
            }
        }
    }

    public let deployment: URL?
    public let byteLimit: Int
    @ObservationIgnored private let fetch: @Sendable (MarkdownImageFetch) async throws -> Data
    private var consents: Set<String> = []
    private var phases: [MarkdownImageSource: Phase] = [:]

    public init(
        deployment: URL?,
        byteLimit: Int = 10 * 1024 * 1024,
        fetch: @escaping @Sendable (MarkdownImageFetch) async throws -> Data
    ) {
        self.deployment = deployment
        self.byteLimit = byteLimit
        self.fetch = fetch
    }

    public func isConsented(scope: String, source: String) -> Bool {
        consents.contains(Self.key(scope, source))
    }

    public func consent(scope: String, source: String) {
        consents.insert(Self.key(scope, source))
    }

    public func phase(_ source: MarkdownImageSource) -> Phase? {
        phases[source]
    }

    /// Starts the load once; a failed load stays failed for the visit.
    public func load(_ source: MarkdownImageSource) async {
        guard phases[source] == nil else { return }
        let request: MarkdownImageFetch
        switch source {
        case .deployment(let url): request = .deployment(url)
        case .external(let url, _): request = .external(url)
        case .inline(let string):
            phases[source] = Self.decodeDataURL(string, byteLimit: byteLimit).flatMap { MarkdownLoadedImage.decode($0) }
                .map(Phase.loaded) ?? .failed
            return
        case .none, .blocked:
            return
        }
        phases[source] = .loading
        let fetch = fetch
        let image = await Task.detached { () -> MarkdownLoadedImage? in
            guard let data = try? await fetch(request) else { return nil }
            return MarkdownLoadedImage.decode(data)
        }.value
        phases[source] = image.map(Phase.loaded) ?? .failed
    }

    private static func key(_ scope: String, _ source: String) -> String {
        "\(scope)\u{0}\(source)"
    }

    /// `data:[<media type>][;base64],<data>`, refused past `byteLimit`
    /// before any decoding.
    static func decodeDataURL(_ string: String, byteLimit: Int) -> Data? {
        guard let comma = string.firstIndex(of: ","), string.lowercased().hasPrefix("data:") else { return nil }
        let header = string[string.index(string.startIndex, offsetBy: 5)..<comma].lowercased()
        let payload = string[string.index(after: comma)...]
        if header.hasSuffix(";base64") {
            guard payload.utf8.count / 4 * 3 <= byteLimit else { return nil }
            return Data(base64Encoded: String(payload), options: .ignoreUnknownCharacters)
        }
        guard payload.utf8.count <= byteLimit * 3, let text = String(payload).removingPercentEncoding else { return nil }
        let data = Data(text.utf8)
        return data.count <= byteLimit ? data : nil
    }
}

extension EnvironmentValues {
    /// The conversation's images; without it, images show as text.
    @Entry public var markdownImages: MarkdownImageStore?
    /// The message an image belongs to, for its load consent.
    @Entry public var markdownImageScope: String = ""
}
