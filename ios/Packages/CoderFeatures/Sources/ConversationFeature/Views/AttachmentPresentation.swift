import CoderModels
import DesignKit
import ImageIO
import QuickLookThumbnailing
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Opens attachments in the viewer over the files of their list, and hands
/// them to the share sheet and Save to Files. Share and Save hand over the local file, never
/// a URL that needs the session token.
@MainActor
@Observable
public final class AttachmentPresenter {
    public let loader: AttachmentLoader
    /// The files previous and next go through, in the order of their list.
    public var files: [AttachmentViewerFile] = []

    var viewer: AttachmentViewerModel?
    var shareItem: SharedFile?
    var exportItem: AttachmentFile?
    var isExporting = false

    public init(loader: AttachmentLoader) {
        self.loader = loader
    }

    /// - Parameter alone: true for a file in the composer, which the chat's list can also have.
    public func open(_ file: ChatFilePart, alone: Bool = false) {
        viewer = AttachmentViewerModel(opening: file, among: alone ? [] : files, loader: loader)
    }

    func share(_ file: ChatFilePart) async {
        guard let url = await loader.url(file) else { return }
        shareItem = SharedFile(url: url)
    }

    func save(_ file: ChatFilePart) async {
        guard let url = await loader.url(file) else { return }
        exportItem = AttachmentFile(url: url)
        isExporting = true
    }

    /// Copies an image as an image and a text file as text.
    func copy(_ file: ChatFilePart) async {
        guard let url = await loader.url(file) else { return }
        if isRasterImageMediaType(file.mediaType), let image = UIImage(contentsOfFile: url.path) {
            UIPasteboard.general.image = image
        } else if let text = try? String(contentsOf: url, encoding: .utf8) {
            UIPasteboard.general.string = text
        }
    }
}

/// Whether Copy applies: images and the text types the web previews.
func isCopyableAttachment(_ mediaType: String) -> Bool {
    isRasterImageMediaType(mediaType) || isTextPreviewAttachmentMediaType(mediaType)
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// A cached attachment as a file for Save to Files and drag and drop.
struct AttachmentFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { file in
            SentTransferredFile(file.url)
        }
        .suggestedFileName { $0.url.lastPathComponent }
    }
}

extension View {
    /// Attaches the presenter's viewer, share sheet and exporter.
    public func attachmentPresentation(_ presenter: AttachmentPresenter?) -> some View {
        modifier(AttachmentPresentationModifier(presenter: presenter))
    }

    func attachmentExport(_ presenter: AttachmentPresenter) -> some View {
        modifier(AttachmentExportModifier(presenter: presenter))
    }
}

private struct AttachmentPresentationModifier: ViewModifier {
    let presenter: AttachmentPresenter?

    func body(content: Content) -> some View {
        if let presenter {
            @Bindable var presenter = presenter
            content
                .environment(presenter)
                .environment(presenter.loader)
                .attachmentExport(presenter)
                .fullScreenCover(item: $presenter.viewer) { AttachmentViewer(model: $0) }
        } else {
            content
        }
    }
}

private struct AttachmentExportModifier: ViewModifier {
    @Bindable var presenter: AttachmentPresenter

    func body(content: Content) -> some View {
        content
            .sheet(item: $presenter.shareItem) { item in
                ShareSheet(items: [item.url])
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea()
            }
            .fileExporter(
                isPresented: $presenter.isExporting,
                item: presenter.exportItem,
                contentTypes: [.data],
                defaultFilename: presenter.exportItem?.url.lastPathComponent
            ) { _ in
                presenter.exportItem = nil
            }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Thumbnails

/// Downsampled images and Quick Look thumbnails, kept in memory by size so
/// a long chat of photos stays light.
enum AttachmentThumbnails {
    private nonisolated(unsafe) static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    /// The thumbnail `image(at:maxPixelSize:)` already made, if any.
    static func cachedImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        cache.object(forKey: imageKey(url, maxPixelSize))
    }

    private static func imageKey(_ url: URL, _ maxPixelSize: CGFloat) -> NSString {
        "\(url.path)#\(Int(maxPixelSize))" as NSString
    }

    /// An ImageIO thumbnail no larger than `maxPixelSize` on its long side.
    static func image(at url: URL, maxPixelSize: CGFloat) async -> UIImage? {
        let key = imageKey(url, maxPixelSize)
        if let cached = cache.object(forKey: key) { return cached }
        let image = await decode(url, maxPixelSize: maxPixelSize)
        if let image { cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4)) }
        return image
    }

    /// The same without keeping it, for the viewer's large pictures.
    static func decode(_ url: URL, maxPixelSize: CGFloat) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else { return nil }
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else { return nil }
            return UIImage(cgImage: cgImage)
        }.value
    }

    /// A Quick Look thumbnail of a document, or nil when it has none.
    static func document(at url: URL, size: CGSize, scale: CGFloat) async -> UIImage? {
        let key = "ql:\(url.path)#\(Int(size.width))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: scale, representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else {
            return nil
        }
        let image = representation.uiImage
        cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4 * scale * scale))
        return image
    }
}

/// The file size on disk, formatted like the web's `prettyBytes`.
func formattedFileSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func fileSize(at url: URL) -> Int64? {
    (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0.map(Int64.init) }
}
