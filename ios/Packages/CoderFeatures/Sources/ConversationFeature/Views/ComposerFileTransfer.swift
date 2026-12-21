import DesignKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A file pasted or dropped on a composer. It takes the picker's path
/// (`routeFiles`, `AgentChatInput.tsx:610-655`).
struct ComposerIncomingFile: Transferable {
    let data: Data
    var name: String
    let mediaType: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let url = received.file
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                ?? UTType(filenameExtension: url.pathExtension)
            return ComposerIncomingFile(
                data: try Data(contentsOf: url, options: .mappedIfSafe),
                name: url.lastPathComponent,
                mediaType: type?.preferredMIMEType ?? ""
            )
        }
    }

    func hand(to attach: AttachHandler) {
        handIncomingFile(data, name: name, mediaType: mediaType, to: attach)
    }
}

extension View {
    /// Files dropped on the composer, with its focus ring while a drag is
    /// over it (`AgentChatInput.tsx:690-712`, `:1029`).
    func composerDropDestination(
        isEnabled: Bool,
        isTargeted: Binding<Bool>,
        attach: AttachHandler
    ) -> some View {
        dropDestination(for: ComposerIncomingFile.self) { files, _ in
            guard isEnabled, !files.isEmpty else { return false }
            for file in files { file.hand(to: attach) }
            return true
        } isTargeted: { targeted in
            isTargeted.wrappedValue = targeted && isEnabled
        }
        .overlay {
            if isEnabled, isTargeted.wrappedValue {
                Label(L10n.string("composer.drop.attach"), systemImage: "paperclip")
                    .labelStyle(.titleAndIcon)
                    .composerChip(isOn: true)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Loads a clipboard item as a file, named by `pastedFileName`.
@MainActor
func loadPastedFile(_ provider: NSItemProvider) async -> ComposerIncomingFile? {
    let loaded = await withCheckedContinuation { continuation in
        _ = provider.loadTransferable(type: ComposerIncomingFile.self) { continuation.resume(returning: try? $0.get()) }
    }
    guard var file = loaded else { return nil }
    let fileExtension = (file.name as NSString).pathExtension
    // The loaded file's type: a copied image lists a private UIKit type
    // (`com.apple.uikit.image`) first, which is not an image type.
    file.name = pastedFileName(
        suggested: provider.suggestedName,
        type: UTType(filenameExtension: fileExtension) ?? provider.registeredContentTypes.first,
        fileExtension: fileExtension
    )
    return file
}

/// A clipboard item arrives as a temporary file with a random name. An
/// image without a suggested name is `image.png`, as a browser names a
/// pasted image; another file is named from its type.
func pastedFileName(suggested: String?, type: UTType?, fileExtension: String) -> String {
    let base = suggested.flatMap { $0.isEmpty ? nil : $0 }
        ?? (type?.conforms(to: .image) == true ? "image" : nil)
        ?? type?.localizedDescription?.replacingOccurrences(of: " ", with: "_")
        ?? "file"
    guard (base as NSString).pathExtension.isEmpty, !fileExtension.isEmpty else { return base }
    return base + "." + fileExtension
}

extension View {
    func composerSurface(shape: RoundedRectangle, isFocused: Bool = false, isDropTarget: Bool = false) -> some View {
        let border = isFocused ? CoderColor.borderControl : CoderColor.border
        return background(CoderColor.surfaceSecondary, in: shape)
            .overlay {
                shape.strokeBorder(isDropTarget ? CoderColor.contentPrimary.opacity(0.72) : border, lineWidth: isDropTarget ? 2 : 1)
                    .allowsHitTesting(false)
            }
    }
}
