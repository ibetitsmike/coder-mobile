import UIKit
import UniformTypeIdentifiers

/// One attachment of a share: words for the prompt, or a file for the chat.
enum SharedItem {
    case text(String)
    case file(URL)

    /// A file is copied into `directory`, which is made for it.
    @MainActor
    static func load(_ provider: NSItemProvider, into directory: URL) async throws -> SharedItem {
        if !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                return .text(try await loadItem(provider, .url) { ($0 as? URL)?.absoluteString })
            }
            // A text file has the type of plain text too, but no string.
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
               let text = try? await loadItem(provider, .plainText, { $0 as? String ?? ($0 as? NSAttributedString)?.string }) {
                return .text(text)
            }
        }
        let types = provider.registeredContentTypes.filter { $0.conforms(to: .data) && !$0.conforms(to: .url) }
        if let type = types.first(where: { $0.preferredFilenameExtension != nil }) {
            return .file(try await copyFile(provider, type, into: directory))
        }
        // A picture shared as an image object has only the type "image".
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier),
           let data = try? await loadItem(provider, .image, { ($0 as? UIImage)?.pngData() }) {
            let base = provider.suggestedName.map { ($0 as NSString).deletingPathExtension }
            return .file(try place(ShareInbox.fileName(suggested: base, file: URL(filePath: "image.png")), in: directory) { try data.write(to: $0) })
        }
        if let type = types.first { return .file(try await copyFile(provider, type, into: directory)) }
        // A file known only by where it is.
        return .file(try await loadItem(provider, .fileURL) { item in
            guard let url = item as? URL ?? (item as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }) else { return nil }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { return nil }
            return try? place(url.lastPathComponent, in: directory) { try FileManager.default.copyItem(at: url, to: $0) }
        })
    }

    /// `loadObject` refuses the strings and images that apps put in a share
    /// as they are, so this asks for the item itself.
    @MainActor
    private static func loadItem<T: Sendable>(
        _ provider: NSItemProvider, _ type: UTType, _ read: @escaping @Sendable ((any NSSecureCoding)?) -> T?
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, error in
                continuation.resume(with: Result {
                    guard let value = read(item) else { throw error ?? CocoaError(.fileReadUnknown) }
                    return value
                })
            }
        }
    }

    @MainActor
    private static func copyFile(_ provider: NSItemProvider, _ type: UTType, into directory: URL) async throws -> URL {
        let suggested = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            // The file is gone once the handler returns.
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                continuation.resume(with: Result {
                    guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                    return try place(ShareInbox.fileName(suggested: suggested, file: url), in: directory) {
                        try FileManager.default.copyItem(at: url, to: $0)
                    }
                })
            }
        }
    }

    private nonisolated static func place(_ name: String, in directory: URL, write: (URL) throws -> Void) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: ShareInbox.protection)
        let url = directory.appending(path: name, directoryHint: .notDirectory)
        try write(url)
        // A copy can keep the protection of the other app's file.
        try FileManager.default.setAttributes(ShareInbox.protection, ofItemAtPath: url.path(percentEncoded: false))
        return url
    }
}
