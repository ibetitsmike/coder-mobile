import CoderModels
import Foundation
import Observation

/// A file the viewer can show, with who sent it where the list knows.
public struct AttachmentViewerFile: Hashable, Sendable {
    public var file: ChatFilePart
    public var sender: String?

    public init(_ file: ChatFilePart, sender: String? = nil) {
        self.file = file
        self.sender = sender
    }

    var name: String { attachmentDisplayName(mediaType: file.mediaType, name: file.name) }
}

/// The files the viewer pages through and the one it shows. Only that file
/// and its two neighbours are fetched.
@MainActor
@Observable
final class AttachmentViewerModel: Identifiable {
    let files: [AttachmentViewerFile]
    let loader: AttachmentLoader
    private(set) var index: Int

    /// Leaves out expired files and repeats of a file. A file the list
    /// lacks, as one in the composer, opens alone.
    init(opening file: ChatFilePart, among list: [AttachmentViewerFile], loader: AttachmentLoader) {
        self.loader = loader
        let opened = loader.cacheKey(file)
        var seen: Set<String> = []
        var files: [AttachmentViewerFile] = []
        var index: Int?
        for candidate in list {
            guard let key = loader.cacheKey(candidate.file), !seen.contains(key) else { continue }
            guard key == opened || loader.state(candidate.file) != .expired else { continue }
            seen.insert(key)
            if key == opened { index = files.count }
            files.append(candidate)
        }
        self.files = index == nil ? [AttachmentViewerFile(file)] : files
        self.index = index ?? 0
        loadAround()
    }

    var current: AttachmentViewerFile { files[index] }
    var hasPrevious: Bool { index > 0 }
    var hasNext: Bool { index < files.count - 1 }

    func show(_ newIndex: Int) {
        guard files.indices.contains(newIndex), newIndex != index else { return }
        index = newIndex
        loadAround()
    }

    /// A failed file waits for Retry.
    private func loadAround() {
        for near in [index, index + 1, index - 1] where files.indices.contains(near) {
            let file = files[near].file
            if case .failed = loader.state(file) { continue }
            loader.load(file)
        }
    }

    func position(_ index: Int) -> String {
        L10n.format("attachment.viewer.position", index + 1, files.count)
    }

    func accessibilityLabel(_ index: Int) -> String {
        files.count == 1 ? files[index].name : L10n.format("attachment.viewer.a11y", files[index].name, index + 1, files.count)
    }
}
