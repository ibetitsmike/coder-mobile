import Foundation
import SwiftUI

/// A file written for the share sheet, the app's stand-in for the web's
/// browser download.
public struct ExportedFile: Identifiable, Equatable, Sendable {
    public var url: URL
    public var id: URL { url }

    public init(url: URL) { self.url = url }
}

public enum FileExport {
    /// Writes `text` to a temporary file named `fileName`.
    public static func file(named fileName: String, text: String) throws -> ExportedFile {
        let folder = try temporaryFolder()
        let url = folder.appendingPathComponent(fileName)
        try Data(text.utf8).write(to: url)
        return ExportedFile(url: url)
    }

    /// Writes the files (paths relative to the archive, `/` allowed) into a
    /// folder named `name` and zips it as `{name}.zip` with the system's
    /// "for uploading" coordination. The archive's entries sit under the
    /// `name` folder.
    public static func zip(named name: String, files: [(path: String, text: String)]) throws -> ExportedFile {
        let fileManager = FileManager.default
        let root = try temporaryFolder()
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files {
            let url = folder.appendingPathComponent(file.path)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.text.utf8).write(to: url)
        }
        let destination = root.appendingPathComponent("\(name).zip")
        var coordinationError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zipped in
            do { try fileManager.copyItem(at: zipped, to: destination) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        return ExportedFile(url: destination)
    }

    private static let folderPrefix = "export-"

    /// Deletes every file that was written for the share sheet.
    public static func removeAll() {
        let root = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where name.hasPrefix(folderPrefix) {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    private static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(folderPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

#if os(iOS)
import UIKit

/// The system share sheet.
public struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    public init(items: [Any]) { self.items = items }

    public func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    public func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension View {
    /// Presents the share sheet for `file` while it is set.
    public func exportSheet(_ file: Binding<ExportedFile?>) -> some View {
        sheet(item: file) { file in
            ActivitySheet(items: [file.url])
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
    }
}
#endif
