import CoderModels
import DesignKit
import CoderModels
import Foundation
import MarkdownKit
import SwiftUI
import UIKit

struct FileView: View {
    @Bindable var model: FilesModel
    @Bindable var file: FileViewModel
    let onClose: () -> Void

    init(model: FilesModel, file: FileViewModel, onClose: @escaping () -> Void) {
        self.model = model
        self.file = file
        self.onClose = onClose
    }

    var body: some View {
        Group {
            if let preview = file.preview {
                previewView(preview)
            } else if let failure = file.failure {
                failureView(failure)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if case .blocked(let block) = model.transfers {
                Text(verbatim: transferBlockMessage(block))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, CoderMetrics.space16)
                    .padding(.vertical, CoderMetrics.space8)
                    .background(CoderColor.surfacePrimary)
            }
        }
        .navigationTitle(Text(verbatim: file.name))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(verbatim: file.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            ToolbarItem(placement: .cancellationAction) {
                Button(role: .close, action: onClose)
            }
            if showsTransferActions {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(L10n.string("files.saveToFiles"), systemImage: "square.and.arrow.down") {
                        model.fileTransfers?.start(
                            file.path, name: file.name, purpose: .save,
                            owner: model, files: model.files
                        )
                    }
                    .disabled(transferActionsDisabled)
                    Button(L10n.string("files.share"), systemImage: "square.and.arrow.up") {
                        model.fileTransfers?.start(
                            file.path, name: file.name, purpose: .share,
                            owner: model, files: model.files
                        )
                    }
                    .disabled(transferActionsDisabled)
                }
            }
        }
        .task {
            await file.load()
            await model.checkTransfers()
        }
    }

    private var showsTransferActions: Bool {
        if model.fileTransfers == nil { return false }
        if case .blocked = model.transfers { return false }
        if let failure = file.failure as? FileFailure {
            return failure.end != .gone && failure.end != .denied
        }
        return true
    }

    private var transferActionsDisabled: Bool {
        model.transfers != .allowed || model.fileTransfers?.isBusy == true
    }

    @ViewBuilder
    private func previewView(_ preview: FilePreview) -> some View {
        switch preview {
        case .text(let text):
            FileTextView(text: text, fileName: file.name)
        case .markdown(let text):
            ScrollView {
                MarkdownView(text)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .image(let image):
            FileImageView(image: image, accessibilityLabel: file.name)
        case .none:
            ContentUnavailableView {
                Text(verbatim: L10n.string("files.noPreview"))
            }
        }
    }

    @ViewBuilder
    private func failureView(_ error: any Error) -> some View {
        if let workspaceError = error as? WorkspaceFilesError, workspaceError == .tooLarge {
            ContentUnavailableView {
                Text(verbatim: fileMessage(error))
            }
        } else {
            ContentUnavailableView {
                Text(verbatim: fileMessage(error))
            } actions: {
                Button(L10n.string("error.retry")) {
                    Task { await file.load() }
                }
                .buttonStyle(.bordered)
            }
        }
    }
}

private struct FileTextView: View {
    let text: FileText
    let fileName: String
    @Environment(\.colorScheme) private var colorScheme
    @State private var highlight: (scheme: ColorScheme, value: AttributedString)?

    var body: some View {
        ScrollView {
            if let highlight, highlight.scheme == colorScheme {
                Text(highlight.value)
                    .coderTextStyle(.code)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(16)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(text.parts.enumerated()), id: \.offset) { _, part in
                        Text(verbatim: HiddenCharacters.shown(part))
                            .coderTextStyle(.code)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                .padding(16)
            }
        }
        .task(id: colorScheme) {
            highlight = nil
            guard let source = text.source else { return }
            let value = await highlightedCode(HiddenCharacters.shown(source), fileName: fileName, colorScheme: colorScheme)
            guard !Task.isCancelled, let value else { return }
            highlight = (scheme: colorScheme, value: value)
        }
    }
}

private struct FileImageView: UIViewRepresentable {
    let image: UIImage
    let accessibilityLabel: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> FileImageScrollView {
        let scrollView = FileImageScrollView()
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = false
        imageView.accessibilityLabel = accessibilityLabel
        imageView.accessibilityTraits = .image
        scrollView.imageView = imageView
        scrollView.addSubview(imageView)
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 5
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.isAccessibilityElement = true
        scrollView.accessibilityLabel = accessibilityLabel
        scrollView.accessibilityTraits = .image
        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        context.coordinator.scrollView = scrollView
        context.coordinator.imageView = imageView
        return scrollView
    }

    func updateUIView(_ scrollView: FileImageScrollView, context: Context) {
        scrollView.imageView?.image = image
        scrollView.accessibilityLabel = accessibilityLabel
        scrollView.imageView?.accessibilityLabel = accessibilityLabel
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: FileImageScrollView?
        weak var imageView: UIImageView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let scrollView, let imageView else { return }
            if scrollView.zoomScale > 1 {
                scrollView.setZoomScale(1, animated: true)
                return
            }
            let point = recognizer.location(in: imageView)
            let width = scrollView.bounds.width / 2.5
            let height = scrollView.bounds.height / 2.5
            let rect = CGRect(
                x: point.x - width / 2,
                y: point.y - height / 2,
                width: width,
                height: height
            )
            scrollView.zoom(to: rect, animated: true)
        }
    }
}

private final class FileImageScrollView: UIScrollView {
    var imageView: UIImageView?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard zoomScale == 1, let imageView else { return }
        if imageView.frame != bounds { imageView.frame = bounds }
        if contentSize != bounds.size { contentSize = bounds.size }
    }
}
