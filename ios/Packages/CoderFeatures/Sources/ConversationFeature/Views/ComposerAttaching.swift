import CoderModels
import DesignKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Attaching

/// How a picker, paste or drop hands a composer a file.
struct AttachHandler {
    /// A file with its bytes in hand: its name, media type, byte size,
    /// optional thumbnail, a `text/plain` file's text, and the loader that
    /// reads (and may shrink) its bytes.
    var attach: (
        _ name: String,
        _ mediaType: String,
        _ size: Int,
        _ previewData: Data?,
        _ textContent: String?,
        _ load: @escaping @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes
    ) -> Void
    /// An image whose bytes, conversion or thumbnail are still being made
    /// off the main thread.
    var attachPreparing: (
        _ name: String,
        _ mediaType: String,
        _ prepare: @escaping @Sendable () async -> PreparedAttachment?
    ) -> Void
}

extension AttachHandler {
    @MainActor init(_ model: ComposerModel) {
        self.init(
            attach: { [model] name, mediaType, size, preview, text, load in
                model.attach(name: name, mediaType: mediaType, size: size, previewData: preview, textContent: text, load: load)
            },
            attachPreparing: { [model] name, mediaType, prepare in
                model.attach(name: name, mediaType: mediaType, preparing: prepare)
            }
        )
    }
}

/// Hands a file's bytes to a composer, with its thumbnail or text. An
/// image's thumbnail is drawn off the main thread: 15 to 86 ms for a
/// camera photo.
func handAttachment(_ data: Data, name: String, mediaType: String, to handler: AttachHandler) {
    guard isRasterImageMediaType(mediaType) else {
        handler.attach(name, mediaType, data.count, nil, composerTextContent(data, mediaType: mediaType), imageLoader(data, mediaType: mediaType))
        return
    }
    handler.attachPreparing(name, mediaType) { await preparedImage(data, mediaType: mediaType) }
}

/// Hands a pasted or dropped file over as the Photos picker does: an image
/// whose type is not on the attachment allowlist goes up as JPEG.
func handIncomingFile(_ data: Data, name: String, mediaType: String, to handler: AttachHandler) {
    guard uploadsAsJPEG(mediaType) else {
        handAttachment(data, name: name, mediaType: mediaType, to: handler)
        return
    }
    handler.attachPreparing(renamed(name, forMediaType: "image/jpeg"), "image/jpeg") { await preparedJPEG(data) }
}

/// HEIC and other camera formats are not on the attachment allowlist, so
/// they go up as JPEG.
func uploadsAsJPEG(_ mediaType: String) -> Bool {
    isRasterImageMediaType(mediaType) && !isChatAttachmentMediaType(mediaType)
}

/// An image converted to JPEG with its thumbnail, made off the main thread.
func preparedJPEG(_ data: Data) async -> PreparedAttachment? {
    guard let jpeg = await Task.detached(priority: .userInitiated, operation: { ImageResizer.jpeg(data) }).value
    else { return nil }
    return await preparedImage(jpeg, mediaType: "image/jpeg")
}

/// The thumbnail of an image and its loader, made off the main thread.
func preparedImage(_ data: Data, mediaType: String) async -> PreparedAttachment {
    await Task.detached(priority: .userInitiated) {
#if DEBUG
        let preview = StreamPerfSpans.measure("attach.thumbnail") { ImageResizer.thumbnail(data) }
#else
        let preview = ImageResizer.thumbnail(data)
#endif
        return PreparedAttachment(data: data, previewData: preview, load: imageLoader(data, mediaType: mediaType))
    }.value
}

/// Reads `data`, shrinking a raster image to the budget when one is given.
private func imageLoader(_ data: Data, mediaType: String) -> @Sendable (_ imageBudgetBytes: Int?) async throws -> AttachmentBytes {
    { budget in
        guard let budget else { return AttachmentBytes(data: data) }
        return ImageResizer.shrink(data, mediaType: mediaType, toFit: budget) ?? AttachmentBytes(data: data)
    }
}

/// A file's bytes without holding them in memory: workspace files have no
/// size cap. They map a private copy, since a mapped file another app
/// shortens would crash this one. The copy is free on the same volume, and
/// its bytes stay readable after the removal.
nonisolated func mappedCopy(of url: URL) throws -> Data {
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.copyItem(at: url, to: copy)
    defer { try? FileManager.default.removeItem(at: copy) }
    return try Data(contentsOf: copy, options: .alwaysMapped)
}

/// Access to a picked file for as long as something holds this, which a
/// composer that turns the file down never does.
private final class SecurityScopedAccess: Sendable {
    private let url: URL
    private let isScoped: Bool

    init(_ url: URL) {
        self.url = url
        isScoped = url.startAccessingSecurityScopedResource()
    }

    deinit { if isScoped { url.stopAccessingSecurityScopedResource() } }
}

/// The Files, Photos and Camera pickers of a composer.
struct AttachmentPickers: ViewModifier {
    @Binding var showsFiles: Bool
    @Binding var showsPhotos: Bool
    @Binding var showsCamera: Bool
    let attach: AttachHandler
    @State private var photoItems: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                for url in urls { attachFile(at: url) }
            }
            .photosPicker(isPresented: $showsPhotos, selection: $photoItems, matching: .images)
            .onChange(of: photoItems) {
                let items = photoItems
                photoItems = []
                for item in items { attachPhoto(item) }
            }
            .fullScreenCover(isPresented: $showsCamera) {
                CameraPicker { image in
                    showsCamera = false
                    guard let image else { return }
                    attach.attachPreparing("image.jpg", "image/jpeg") {
                        guard let jpeg = await Task.detached(priority: .userInitiated, operation: { image.jpegData(compressionQuality: 0.9) }).value
                        else { return nil }
                        return await preparedImage(jpeg, mediaType: "image/jpeg")
                    }
                }
                .ignoresSafeArea()
            }
    }

    private func attachFile(at url: URL) {
        let access = SecurityScopedAccess(url)
        let values = try? url.resourceValues(forKeys: [.contentTypeKey])
        let mediaType = values?.contentType?.preferredMIMEType ?? ""
        if !isChatAttachmentMediaType(mediaType), !isRasterImageMediaType(mediaType) {
            attach.attachPreparing(url.lastPathComponent, mediaType) {
                await Task.detached(priority: .userInitiated) {
                    guard let data = withExtendedLifetime(access, { try? mappedCopy(of: url) }) else { return nil }
                    return PreparedAttachment(data: data, previewData: nil) { _ in AttachmentBytes(data: data) }
                }.value
            }
            return
        }
        guard let data = withExtendedLifetime(access, { try? Data(contentsOf: url) }) else { return }
        hand(data, name: url.lastPathComponent, mediaType: mediaType)
    }

    /// The chip shows at once, so several photos keep the order picked,
    /// and the read, any conversion and the thumbnail run off the main
    /// thread.
    private func attachPhoto(_ item: PhotosPickerItem) {
        let type = item.supportedContentTypes.first { $0.conforms(to: .image) }
        let pickedType = type?.preferredMIMEType ?? ""
        // Browsers name a pasted picture "image" too.
        let pickedName = "image.\(type?.preferredFilenameExtension ?? "jpg")"
        let converts = pickedType.isEmpty || uploadsAsJPEG(pickedType)
        let mediaType = converts ? "image/jpeg" : pickedType
        let name = converts ? renamed(pickedName, forMediaType: "image/jpeg") : pickedName
        attach.attachPreparing(name, mediaType) {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
            return converts ? await preparedJPEG(data) : await preparedImage(data, mediaType: mediaType)
        }
    }

    private func hand(_ data: Data, name: String, mediaType: String) {
        handAttachment(data, name: name, mediaType: mediaType, to: attach)
    }
}

extension View {
    func attachmentPickers(
        showsFiles: Binding<Bool>,
        showsPhotos: Binding<Bool>,
        showsCamera: Binding<Bool>,
        attach: AttachHandler
    ) -> some View {
        modifier(AttachmentPickers(showsFiles: showsFiles, showsPhotos: showsPhotos, showsCamera: showsCamera, attach: attach))
    }
}

/// The system camera. Devices without one (the simulator) leave the menu
/// item out.
struct CameraPicker: UIViewControllerRepresentable {
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// Nil when the user cancels.
    let onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraPicker

        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onFinish(nil)
        }
    }
}
