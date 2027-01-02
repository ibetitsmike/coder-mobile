import DesignKit
import ImageIO
import SwiftUI
import UIKit
import VisionKit

/// The sizes a picture is decoded at: for the screen at first, and with more
/// detail only while it is zoomed.
enum PictureDetail {
    /// About 96 MB once decoded.
    static let maximumPixels: CGFloat = 24_000_000
    /// About 32 MB for a frame. The system decodes the frames of an animation in full size.
    static let maximumAnimatedPixels: CGFloat = 8_000_000

    static func canAnimate(_ size: CGSize) -> Bool { size.width * size.height <= maximumAnimatedPixels }

    /// The longest side of a decode with all the detail the limit allows.
    static func longSide(of size: CGSize) -> CGFloat {
        let pixels = size.width * size.height
        let scale = pixels > maximumPixels ? (maximumPixels / pixels).squareRoot() : 1
        return (max(size.width, size.height) * scale).rounded(.down)
    }

    /// Until a pixel of the picture covers 1.5 of the screen, and at least
    /// four times.
    static func maximumZoom(pixels: CGSize, fitted: CGSize, displayScale: CGFloat) -> CGFloat {
        guard fitted.width > 0 else { return 4 }
        return max(4, pixels.width / (fitted.width * displayScale) * 1.5)
    }

    /// The size as shown, turned by the file's orientation.
    static func pixelSize(at url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0
        else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        return orientation > 4 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}

struct ZoomablePicture: UIViewRepresentable {
    let url: URL
    let name: String
    let onClose: () -> Void
    let onUnreadable: () -> Void

    func makeUIView(context: Context) -> ZoomablePictureView {
        ZoomablePictureView(url: url, name: name, onClose: onClose, onUnreadable: onUnreadable)
    }

    func updateUIView(_ view: ZoomablePictureView, context: Context) {}
}

final class ZoomablePictureView: UIScrollView, UIScrollViewDelegate {
    private let url: URL
    private let onClose: () -> Void
    private let onUnreadable: () -> Void
    private let picture = UIImageView()
    private let textSelection = ImageAnalysisInteraction()
    private let swipeDown = UISwipeGestureRecognizer()
    private var pixels: CGSize?
    private var laidOutSize = CGSize.zero
    private var screenImage: UIImage?
    private var work: Task<Void, Never>?
    private var detail: Task<Void, Never>?
    private var animation: PictureAnimation?

    init(url: URL, name: String, onClose: @escaping () -> Void, onUnreadable: @escaping () -> Void) {
        self.url = url
        self.onClose = onClose
        self.onUnreadable = onUnreadable
        super.init(frame: .zero)
        delegate = self
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        picture.isUserInteractionEnabled = true
        picture.isAccessibilityElement = true
        picture.accessibilityTraits = .image
        picture.accessibilityLabel = L10n.format("attachment.a11y.image", name)
        picture.addInteraction(textSelection)
        addSubview(picture)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        swipeDown.direction = .down
        swipeDown.addTarget(self, action: #selector(close))
        addGestureRecognizer(swipeDown)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else { start() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if laidOutSize != bounds.size { fit() }
        center()
    }

    private func start() {
        guard work == nil else { return }
        let url = url
        let longSide = max(window?.screen.nativeBounds.height ?? 0, 1_000)
        work = Task { [weak self] in
            let pixels = await Task.detached { PictureDetail.pixelSize(at: url) }.value
            let image = await AttachmentThumbnails.decode(url, maxPixelSize: longSide)
            guard !Task.isCancelled, let self else { return }
            guard let pixels, let image else { return onUnreadable() }
            self.pixels = pixels
            screenImage = image
            picture.image = image
            fit()
            if AccessibilitySettings.animatedImagesEnabled, PictureDetail.canAnimate(pixels) {
                animation = PictureAnimation(url: url) { [weak self] in self?.picture.image = $0 }
            }
            guard ImageAnalyzer.isSupported, animation == nil,
                  let analysis = try? await ImageAnalyzer().analyze(image, configuration: .init([.text, .machineReadableCode])),
                  !Task.isCancelled
            else { return }
            textSelection.analysis = analysis
            textSelection.preferredInteractionTypes = .automatic
        }
    }

    private func stop() {
        work?.cancel()
        work = nil
        animation?.stop()
        animation = nil
        dropDetail()
        setZoomScale(1, animated: false)
    }

    private func fit() {
        laidOutSize = bounds.size
        guard let pixels, bounds.width > 0, bounds.height > 0 else { return }
        setZoomScale(1, animated: false)
        // A small picture keeps its size rather than blur.
        let scale = min(bounds.width / pixels.width, bounds.height / pixels.height, 1)
        let fitted = CGSize(width: pixels.width * scale, height: pixels.height * scale)
        picture.frame = CGRect(origin: .zero, size: fitted)
        contentSize = fitted
        maximumZoomScale = PictureDetail.maximumZoom(pixels: pixels, fitted: fitted, displayScale: traitCollection.displayScale)
        center()
    }

    private func center() {
        contentInset = UIEdgeInsets(
            top: max((bounds.height - picture.frame.height) / 2, 0), left: max((bounds.width - picture.frame.width) / 2, 0),
            bottom: 0, right: 0
        )
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        center()
        swipeDown.isEnabled = zoomScale <= 1
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if scale > 1 { loadDetail() } else { dropDetail() }
    }

    private func loadDetail() {
        guard detail == nil, animation == nil, let pixels, let screenImage else { return }
        let longSide = PictureDetail.longSide(of: pixels)
        guard longSide > max(screenImage.size.width, screenImage.size.height) else { return }
        detail = Task { [weak self, url] in
            let image = await AttachmentThumbnails.decode(url, maxPixelSize: longSide)
            guard !Task.isCancelled, let self, let image else { return }
            picture.image = image
        }
    }

    private func dropDetail() {
        detail?.cancel()
        detail = nil
        if let screenImage { picture.image = screenImage }
    }

    @objc private func close() { onClose() }

    @objc private func toggleZoom(_ tap: UITapGestureRecognizer) {
        let animated = !UIAccessibility.isReduceMotionEnabled
        if zoomScale > 1 { return setZoomScale(1, animated: animated) }
        let point = tap.location(in: picture)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: animated)
    }
}

/// Plays a GIF or another picture with frames, one frame in memory at a time.
@MainActor
private final class PictureAnimation {
    private var isStopped = false

    init?(url: URL, show: @escaping (UIImage) -> Void) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 1,
              CGAnimateImageAtURLWithBlock(url as CFURL, nil, { [weak self] _, frame, stop in
                  MainActor.assumeIsolated {
                      guard let self, !self.isStopped else {
                          stop.pointee = true
                          return
                      }
                      show(UIImage(cgImage: frame))
                  }
              }) == noErr
        else { return nil }
    }

    func stop() { isStopped = true }
}
