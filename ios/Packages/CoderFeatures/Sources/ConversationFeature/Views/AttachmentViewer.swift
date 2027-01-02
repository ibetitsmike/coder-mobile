import CoderModels
import DesignKit
import MarkdownKit
import PDFKit
import QuickLook
import SwiftUI
import UIKit

/// The full screen viewer: a page per file, previous and next, and a strip
/// of small pictures.
struct AttachmentViewer: View {
    let model: AttachmentViewerModel
    /// Its own presenter, since the one below already presents the viewer.
    @State private var actions: AttachmentPresenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    init(model: AttachmentViewerModel) {
        self.model = model
        _actions = State(initialValue: AttachmentPresenter(loader: model.loader))
    }

    var body: some View {
        let file = model.current.file
        let state = model.loader.state(file)
        NavigationStack {
            VStack(spacing: 0) {
                AttachmentPager(model: model, index: model.index, openURL: openURL) { dismiss() }
                if model.files.count > 1 { navigation }
            }
            .background(CoderColor.surfacePrimary.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                ToolbarItem(placement: .principal) { title(state) }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(L10n.string("attachment.share"), systemImage: "square.and.arrow.up") { Task { await actions.share(file) } }
                        .disabled(model.loader.loadedURL(file) == nil)
                    Menu(L10n.string("attachment.viewer.actions"), systemImage: "ellipsis") {
                        Button(L10n.string("attachment.saveToFiles"), systemImage: "folder") { Task { await actions.save(file) } }
                        if isCopyableAttachment(file.mediaType) {
                            Button(L10n.string("attachment.copy"), systemImage: "doc.on.doc") { Task { await actions.copy(file) } }
                        }
                    }
                    .disabled(model.loader.loadedURL(file) == nil)
                }
            }
        }
        .attachmentExport(actions)
        .onDisappear { model.close() }
        .onChange(of: model.index) { _, index in
            AccessibilityNotification.Announcement(model.accessibilityLabel(index)).post()
        }
    }

    private func title(_ state: AttachmentLoader.State) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: model.current.name)
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .truncationMode(.middle)
            if let detail = detail(state) {
                Text(verbatim: detail)
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([model.accessibilityLabel(model.index), detail(state)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isHeader)
    }

    private func detail(_ state: AttachmentLoader.State) -> String? {
        let file = model.current.file
        var size: Int64?
        if case .loaded(let url) = state { size = fileSize(at: url) }
        let parts = [model.current.sender, attachmentBadgeLabel(mediaType: file.mediaType, name: file.name), size.map(formattedFileSize)]
        return nonEmpty(parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
    }

    private var navigation: some View {
        VStack(spacing: CoderMetrics.space8) {
            ViewerStrip(model: model)
            HStack(spacing: CoderMetrics.space24) {
                step("attachment.viewer.previous", "chevron.backward", by: -1, enabled: model.hasPrevious, key: .leftArrow)
                Text(verbatim: model.position(model.index))
                    .coderTextStyle(.callout)
                    .monospacedDigit()
                    .foregroundStyle(CoderColor.contentPrimary)
                    .accessibilityLabel(model.accessibilityLabel(model.index))
                step("attachment.viewer.next", "chevron.forward", by: 1, enabled: model.hasNext, key: .rightArrow)
            }
        }
        .padding(.vertical, CoderMetrics.space8)
    }

    private func step(_ label: String, _ symbol: String, by offset: Int, enabled: Bool, key: KeyEquivalent) -> some View {
        Button { model.show(model.index + offset) } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(enabled ? CoderColor.contentPrimary : CoderColor.contentDisabled)
                .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .keyboardShortcut(key, modifiers: [])
        .accessibilityLabel(L10n.string(label))
    }
}

/// A page whose file is not here: loading, failed or expired.
private struct AttachmentViewerStatus: View {
    let state: AttachmentLoader.State
    let onRetry: () -> Void

    var body: some View {
        Group {
            switch state {
            case .expired:
                message(L10n.string("attachment.expired"), L10n.string("attachment.expiredExplanation"))
            case .failed(let detail):
                VStack(spacing: CoderMetrics.space16) {
                    message(L10n.string("attachment.failed"), detail)
                    Button(L10n.string("conversation.loadRetry"), action: onRetry).outlineActionStyle()
                }
            case .idle, .loading, .loaded:
                ProgressView().tint(CoderColor.contentSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private func message(_ title: String, _ detail: String?) -> some View {
        VStack(spacing: CoderMetrics.space8) {
            Image(systemName: "exclamationmark.triangle")
                .scaledGlyph(size: 24)
                .foregroundStyle(CoderColor.warning)
                .accessibilityHidden(true)
            Text(title).coderTextStyle(.rowTitle).foregroundStyle(CoderColor.contentPrimary)
            if let detail {
                Text(verbatim: detail).coderTextStyle(.callout).foregroundStyle(CoderColor.contentSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, CoderMetrics.space24)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Strip

private struct ViewerStrip: View {
    let model: AttachmentViewerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: CoderMetrics.space4) {
                    ForEach(model.files.indices, id: \.self) { index in
                        Button { model.show(index) } label: {
                            ViewerStripTile(file: model.files[index].file, loader: model.loader, isSelected: index == model.index)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(model.accessibilityLabel(index))
                        .accessibilityAddTraits(index == model.index ? .isSelected : [])
                    }
                }
                .padding(.horizontal, CoderMetrics.space16)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.center, for: .alignment)
            .frame(height: CoderMetrics.touchTarget)
            .onAppear { proxy.scrollTo(model.index, anchor: .center) }
            .onChange(of: model.index) { _, index in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }
}

private struct ViewerStripTile: View {
    let file: ChatFilePart
    let loader: AttachmentLoader
    let isSelected: Bool
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var holdsFile = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CoderMetrics.tileSmallRadius, style: .continuous)
        let url = loader.loadedURL(file)
        CoderColor.surfaceSecondary
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(CoderColor.contentSecondary)
                }
            }
            .frame(width: CoderMetrics.touchTarget, height: CoderMetrics.touchTarget)
            .clipShape(shape)
            .overlay(shape.strokeBorder(isSelected ? CoderColor.contentLink : CoderColor.border, lineWidth: isSelected ? 2 : 1))
            .contentShape(Rectangle())
            .task(id: url) {
                guard isRasterImageMediaType(file.mediaType) else { return }
                if let url {
                    image = await AttachmentThumbnails.image(at: url, maxPixelSize: CoderMetrics.touchTarget * 2 * displayScale)
                } else {
                    // A tile that only passes by fetches nothing.
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled, !holdsFile else { return }
                    holdsFile = true
                    loader.hold(file)
                }
            }
            .onDisappear {
                if holdsFile { loader.release(file) }
                holdsFile = false
            }
    }

    private var symbol: String {
        switch loader.state(file) {
        case .expired, .failed: "exclamationmark.triangle"
        default:
            if isRasterImageMediaType(file.mediaType) { "photo" }
            else if isTextPreviewAttachmentMediaType(file.mediaType) { "doc.text" }
            else if file.mediaType.hasPrefix("video/") { "play.rectangle" }
            else { "doc" }
        }
    }
}

// MARK: - Pages

/// One page per file with the system's swipe. It makes the shown page and
/// its neighbours and lets go of the others.
private struct AttachmentPager: UIViewControllerRepresentable {
    let model: AttachmentViewerModel
    let index: Int
    /// Handed over, because a page is a hosting controller of its own.
    let openURL: OpenURLAction
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator { Coordinator(model: model, openURL: openURL, onClose: onClose) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = UIPageViewController(
            transitionStyle: .scroll, navigationOrientation: .horizontal,
            options: [.interPageSpacing: CoderMetrics.space16]
        )
        pager.dataSource = model.files.count > 1 ? context.coordinator : nil
        pager.delegate = context.coordinator
        pager.setViewControllers([context.coordinator.page(index)], direction: .forward, animated: false)
        return pager
    }

    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        context.coordinator.reduceMotion = reduceMotion
        context.coordinator.settle(pager)
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        private let model: AttachmentViewerModel
        private let openURL: OpenURLAction
        private let onClose: () -> Void
        var reduceMotion = false
        private var isMoving = false

        init(model: AttachmentViewerModel, openURL: OpenURLAction, onClose: @escaping () -> Void) {
            self.model = model
            self.openURL = openURL
            self.onClose = onClose
        }

        func page(_ index: Int) -> AttachmentPageController {
            AttachmentPageController(index: index, view: AttachmentPage(file: model.files[index].file, loader: model.loader, openURL: openURL, onClose: onClose))
        }

        /// Goes to the model's file. A move that is under way ends first,
        /// since the pager mixes up its pages when two overlap.
        func settle(_ pager: UIPageViewController) {
            guard !isMoving, let shown = (pager.viewControllers?.first as? AttachmentPageController)?.index, shown != model.index
            else { return }
            let animated = !reduceMotion && abs(shown - model.index) == 1
            isMoving = animated
            pager.setViewControllers(
                [page(model.index)], direction: model.index > shown ? .forward : .reverse, animated: animated
            ) { [weak self, weak pager] _ in
                guard animated, let self, let pager else { return }
                isMoving = false
                settle(pager)
            }
        }

        private func neighbour(of controller: UIViewController, by offset: Int) -> UIViewController? {
            guard let index = (controller as? AttachmentPageController)?.index, model.files.indices.contains(index + offset) else { return nil }
            return page(index + offset)
        }

        func pageViewController(_ pager: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? {
            neighbour(of: controller, by: -1)
        }

        func pageViewController(_ pager: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? {
            neighbour(of: controller, by: 1)
        }

        func pageViewController(_ pager: UIPageViewController, willTransitionTo pending: [UIViewController]) {
            isMoving = true
        }

        func pageViewController(
            _ pager: UIPageViewController, didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController], transitionCompleted completed: Bool
        ) {
            isMoving = false
            if completed, let page = pager.viewControllers?.first as? AttachmentPageController { model.show(page.index) }
            settle(pager)
        }
    }
}

private final class AttachmentPageController: UIHostingController<AttachmentPage> {
    let index: Int

    init(index: Int, view: AttachmentPage) {
        self.index = index
        super.init(rootView: view)
        self.view.backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// Pictures, PDFs and text are drawn in the app, since a swipe over the
/// system's preview never reaches the pages. Every other type is that
/// preview, with the sides left free for the swipe.
private struct AttachmentPage: View {
    let file: ChatFilePart
    let loader: AttachmentLoader
    let openURL: OpenURLAction
    let onClose: () -> Void
    @State private var isUnreadable = false

    var body: some View {
        let state = loader.state(file)
        if case .loaded(let url) = state {
            switch AttachmentPageKind(mediaType: file.mediaType) {
            case .picture where !isUnreadable:
                ZoomablePicture(
                    url: url, name: attachmentDisplayName(mediaType: file.mediaType, name: file.name),
                    onClose: onClose, onUnreadable: { isUnreadable = true }
                )
            case .pdf where !isUnreadable:
                PDFPage(url: url, openURL: openURL) { isUnreadable = true }
            case .text where !isUnreadable:
                TextPage(url: url) { isUnreadable = true }
            default:
                FilePreview(url: url, openURL: openURL)
                    .padding(.horizontal, CoderMetrics.space24)
                    .contentShape(Rectangle())
            }
        } else {
            AttachmentViewerStatus(state: state) { loader.retry(file) }
        }
    }
}

enum AttachmentPageKind {
    case picture, pdf, text, system

    init(mediaType: String) {
        if isRasterImageMediaType(mediaType) {
            self = .picture
        } else if mediaType == "application/pdf" {
            self = .pdf
        } else if isTextPreviewAttachmentMediaType(mediaType), mediaType != "text/csv" {
            self = .text
        } else {
            // The system shows a CSV file as a table.
            self = .system
        }
    }
}

private struct PDFPage: UIViewRepresentable {
    let url: URL
    let openURL: OpenURLAction
    let onUnreadable: () -> Void

    func makeCoordinator() -> Links { Links(openURL: openURL) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.delegate = context.coordinator
        view.backgroundColor = UIColor(CoderColor.surfaceSecondary)
        view.autoScales = true
        // The system's preview asks for a password.
        if let document = PDFDocument(url: url), !document.isLocked {
            view.document = document
        } else {
            Task { onUnreadable() }
        }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}

    /// Without this the view opens every link of the file by itself, with any scheme.
    @MainActor
    final class Links: NSObject, @MainActor PDFViewDelegate {
        private let openURL: OpenURLAction

        init(openURL: OpenURLAction) { self.openURL = openURL }

        func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
            openDocumentLink(url, in: sender.window, openURL: openURL)
        }
    }
}

/// The rule for links in chats (DECISIONS P100), without mail addresses.
func documentLinkMayOpen(_ url: URL) -> Bool { url.isWebLink && url.user() == nil }

/// Always asks, since what stands on the page need not be the address.
@MainActor
private func openDocumentLink(_ url: URL, in window: UIWindow?, openURL: OpenURLAction) {
    guard documentLinkMayOpen(url) else { return }
    LinkQuestion.ask(url, in: window) { openURL(url) }
}

private struct TextPage: View {
    let url: URL
    let onUnreadable: () -> Void
    @State private var text: String?

    var body: some View {
        ZStack {
            if let text {
                SelectableText(text: text)
            } else {
                ProgressView().tint(CoderColor.contentSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard text == nil else { return }
            let url = url
            if let read = await Task.detached(operation: { viewerText(at: url) }).value { text = read } else { onUnreadable() }
        }
    }
}

/// The text of a file the viewer draws itself: UTF-8 and at most 2 MB.
func viewerText(at url: URL, limit: Int64 = 2 * 1024 * 1024) -> String? {
    guard let size = fileSize(at: url), size <= limit, let data = try? Data(contentsOf: url) else { return nil }
    return String(data: data, encoding: .utf8)
}

private struct SelectableText: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.alwaysBounceVertical = true
        view.backgroundColor = .clear
        view.textColor = UIColor(CoderColor.contentPrimary)
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.font = UIFontMetrics(forTextStyle: .callout).scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {}
}

/// The system's preview of one file, which reads it in its own process.
private struct FilePreview: UIViewControllerRepresentable {
    let url: URL
    let openURL: OpenURLAction

    func makeCoordinator() -> Source { Source(url: url, openURL: openURL) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Source: NSObject, QLPreviewControllerDataSource, @MainActor QLPreviewControllerDelegate {
        private let url: URL
        private let openURL: OpenURLAction

        init(url: URL, openURL: OpenURLAction) {
            self.url = url
            self.openURL = openURL
        }

        func previewController(_ controller: QLPreviewController, shouldOpen url: URL, for item: any QLPreviewItem) -> Bool {
            openDocumentLink(url, in: controller.view.window, openURL: openURL)
            return false
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
    }
}
