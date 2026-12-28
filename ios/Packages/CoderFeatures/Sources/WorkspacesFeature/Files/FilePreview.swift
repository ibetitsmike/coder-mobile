import Foundation
import ImageIO
import Observation
import UIKit

struct FileText: Sendable, Equatable {
    let parts: [String]
    let source: String?
}

enum FilePreview: Sendable {
    case text(FileText)
    case markdown(String)
    case image(UIImage)
    case none
}

@MainActor
@Observable
final class FileViewModel: Identifiable, Hashable {
    static let limit = 10 * 1024 * 1024

    let path: Data
    let entry: FileEntry
    var name: String {
        let bytes = [UInt8](path)
        let last = bytes.lastIndex(of: 47).map { Array(bytes[($0 + 1)...]) } ?? bytes
        return fileNameText(String(decoding: last, as: UTF8.self))
    }
    private(set) var preview: FilePreview?
    private(set) var failure: (any Error)?

    @ObservationIgnored private let files: WorkspaceFiles

    init(path: Data, entry: FileEntry, files: WorkspaceFiles) {
        self.path = path
        self.entry = entry
        self.files = files
    }

    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }

    nonisolated static func == (lhs: FileViewModel, rhs: FileViewModel) -> Bool {
        lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }

    func load() async {
        guard preview == nil else { return }
        failure = nil
        if !entry.isLink && entry.size > Int64(Self.limit) {
            failure = WorkspaceFilesError.tooLarge
            return
        }
        do {
            let data = try await files.read(path, limit: Self.limit)
            try Task.checkCancellation()
            let decoded = await decodeFilePreview(data, name: name)
            try Task.checkCancellation()
            preview = decoded
        } catch is CancellationError {
        } catch {
            failure = error
        }
    }
}

private func decodeFilePreview(_ data: Data, name: String) async -> FilePreview {
    await Task.detached(priority: .userInitiated) { () -> FilePreview in
        let ending: String?
        if let dot = name.lastIndex(of: "."), dot > name.startIndex {
            ending = String(name[name.index(after: dot)...]).lowercased()
        } else {
            ending = nil
        }
        if let ending, ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic"].contains(ending) {
            guard let image = decodeFileImage(data) else { return .none }
            return .image(image)
        }
        if data.prefix(8000).contains(0) { return .none }
        let text = String(decoding: data, as: UTF8.self)
        if let ending, (ending == "md" || ending == "markdown"), text.count <= 100_000 {
            return .markdown(text)
        }
        return .text(makeFileText(text))
    }.value
}

private func makeFileText(_ text: String) -> FileText {
    let parts = fileTextRanges(text).map { range in
        var part = String(text[range])
        if part.last?.isNewline == true { part.removeLast() }
        return part
    }
    return FileText(parts: parts, source: text.count <= 16 * 1024 ? text : nil)
}

private func fileTextRanges(_ text: String) -> [Range<String.Index>] {
    guard !text.isEmpty else { return [] }
    var ranges: [Range<String.Index>] = []
    var start = text.startIndex
    while start < text.endIndex {
        var index = start
        var count = 0
        var lines = 0
        while index < text.endIndex {
            let character = text[index]
            index = text.index(after: index)
            count += 1
            if character.isNewline {
                lines += 1
                if lines == 200 { break }
            }
            if count == 16_000 { break }
        }
        ranges.append(start..<index)
        start = index
    }
    return ranges
}

private func decodeFileImage(_ data: Data) -> UIImage? {
    guard let source = CGImageSourceCreateWithData(
        data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary
    ) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: 4096,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        return nil
    }
    return UIImage(cgImage: image)
}
